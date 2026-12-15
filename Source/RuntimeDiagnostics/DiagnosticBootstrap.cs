// GrimWorld external development tools
// Author: Harrow Krodarius

using System;
using System.IO;
using System.Text.Json;
using HarmonyLib;
using Verse;

namespace GrimWorld.RuntimeDiagnostics
{
    /// <summary>
    /// Activates diagnostic testing only for an explicitly authorized
    /// isolated RuntimeTestRunner process.
    /// </summary>
    [StaticConstructorOnStartup]
    public static class DiagnosticBootstrap
    {
        #region Configuration

        private const string HarmonyId =
            "HarrowKrodarius.GrimWorld.RuntimeDiagnostics";

        private const string RunArgument = "gw-runtime-run";

        private const string RequestFile = "gw-runtime-request.json";

        private const string ReportFile = "gw-runtime-report.json";

        private const string LogPrefix = "[GW Runtime Diagnostics] ";

        private static readonly JsonSerializerOptions JsonOptions = new()
        {
            PropertyNameCaseInsensitive = true,
            WriteIndented = true
        };

        private static DiagnosticRequest request;

        private static string dataDirectory;

        private static bool executed;

        #endregion

        #region Initialization

        static DiagnosticBootstrap()
        {
            try
            {
                if (!TryLoadRequest())
                    return;

                var harmony = new Harmony(HarmonyId);

                var target = AccessTools.Method(
                    typeof(UIRoot_Entry),
                    nameof(UIRoot_Entry.UIRootUpdate));

                var postfix = AccessTools.Method(
                    typeof(DiagnosticBootstrap),
                    nameof(EntryUpdatePostfix));

                if (target == null || postfix == null)
                {
                    throw new InvalidOperationException(
                        "Unable to resolve the diagnostic lifecycle hook.");
                }

                harmony.Patch(
                    target,
                    postfix: new HarmonyMethod(postfix));

                Log.Message(
                    LogPrefix +
                    "Authorized diagnostic run initialized: " +
                    request.RunId);
            }
            catch (Exception exception)
            {
                Log.Error(
                    LogPrefix +
                    "Diagnostic initialization failed:\n" +
                    exception);
            }
        }

        #endregion

        #region Request Authorization

        /// <summary>
        /// Verifies the launch arguments and loads a matching
        /// diagnostic request from the isolated data directory.
        /// </summary>
        private static bool TryLoadRequest()
        {
            if (!GenCommandLine.TryGetCommandLineArg(
                    RunArgument,
                    out string runId) ||
                string.IsNullOrWhiteSpace(runId))
            {
                return false;
            }

            if (!Guid.TryParseExact(runId, "N", out _))
            {
                throw new InvalidOperationException(
                    "Invalid diagnostic run identifier.");
            }

            if (!GenCommandLine.TryGetCommandLineArg(
                    "savedatafolder",
                    out string requestedDirectory) ||
                string.IsNullOrWhiteSpace(requestedDirectory))
            {
                throw new InvalidOperationException(
                    "An explicit isolated save-data directory is required.");
            }

            dataDirectory = NormalizePath(
                GenFilePaths.SaveDataFolderPath);

            if (!PathsMatch(dataDirectory, requestedDirectory))
            {
                throw new InvalidOperationException(
                    "Actual save-data directory differs from the launch argument.");
            }

            // The runner creates a unique directory using the run ID.
            // This prevents accidental activation against normal game data.
            if (!string.Equals(
                    Path.GetFileName(dataDirectory),
                    runId,
                    StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException(
                    "Isolated data directory does not match the run identifier.");
            }

            string requestPath = Path.Combine(
                dataDirectory,
                RequestFile);

            if (!File.Exists(requestPath))
            {
                throw new FileNotFoundException(
                    "Diagnostic request file not found.",
                    requestPath);
            }

            var loadedRequest =
                JsonSerializer.Deserialize<DiagnosticRequest>(
                    File.ReadAllText(requestPath),
                    JsonOptions);

            if (loadedRequest == null ||
                loadedRequest.SchemaVersion != 1)
            {
                throw new InvalidOperationException(
                    "Unsupported diagnostic request schema.");
            }

            if (!string.Equals(
                    loadedRequest.RunId,
                    runId,
                    StringComparison.Ordinal))
            {
                throw new InvalidOperationException(
                    "Diagnostic request identifier mismatch.");
            }

            if (!PathsMatch(
                    loadedRequest.ExpectedDataDirectory,
                    dataDirectory))
            {
                throw new InvalidOperationException(
                    "Diagnostic request data directory mismatch.");
            }

            if (loadedRequest.ExpectedMods == null ||
                loadedRequest.ExpectedMods.Count == 0)
            {
                throw new InvalidOperationException(
                    "The expected module list must not be empty.");
            }

            request = loadedRequest;

            return true;
        }

        private static string NormalizePath(string path)
        {
            return Path.TrimEndingDirectorySeparator(
                Path.GetFullPath(path));
        }

        private static bool PathsMatch(
            string first,
            string second)
        {
            return string.Equals(
                NormalizePath(first),
                NormalizePath(second),
                StringComparison.OrdinalIgnoreCase);
        }

        #endregion

        #region Runtime Lifecycle

        /// <summary>
        /// Executes diagnostics once the entry interface has updated
        /// and native initialization has completed.
        /// </summary>
        private static void EntryUpdatePostfix()
        {
            if (executed || request == null)
                return;

            if (!PlayDataLoader.Loaded ||
                !StaticConstructorOnStartupUtility.coreStaticAssetsLoaded ||
                LongEventHandler.AnyEventNowOrWaiting)
            {
                return;
            }

            executed = true;

            DiagnosticReport report;

            try
            {
                report = DiagnosticChecks.Execute(
                    request,
                    dataDirectory);
            }
            catch (Exception exception)
            {
                report = new DiagnosticReport
                {
                    RunId = request.RunId,
                    DataDirectory = dataDirectory,
                    Passed = false
                };

                report.Checks.Add(new CheckResult
                {
                    Name = "Diagnostic execution",
                    Passed = false,
                    Details = exception.ToString()
                });
            }

            report.CompletedUtc =
                DateTime.UtcNow.ToString("O");

            try
            {
                WriteReport(report);

                Log.Message(
                    LogPrefix +
                    "Diagnostic run completed: " +
                    (report.Passed ? "PASS" : "FAIL"));
            }
            catch (Exception exception)
            {
                Log.Error(
                    LogPrefix +
                    "Unable to write diagnostic report:\n" +
                    exception);
            }

            if (request.ShutdownAfterTest)
            {
                try
                {
                    Root.Shutdown();
                }
                catch (Exception exception)
                {
                    Log.Error(
                        LogPrefix +
                        "Native shutdown failed:\n" +
                        exception);
                }
            }
        }

        #endregion

        #region Report Output

        /// <summary>
        /// Publishes a complete report using a temporary file,
        /// avoiding partially written JSON results.
        /// </summary>
        private static void WriteReport(DiagnosticReport report)
        {
            string target = Path.Combine(
                dataDirectory,
                ReportFile);

            string temporary = target + ".tmp";

            File.WriteAllText(
                temporary,
                JsonSerializer.Serialize(report, JsonOptions));

            File.Move(
                temporary,
                target,
                overwrite: true);
        }

        #endregion
    }
}
