// GrimWorld external development tools
// Author: Harrow Krodarius

using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using HarmonyLib;
using Verse;

namespace GrimWorld.RuntimeDiagnostics
{
    /// <summary>
    /// Executes read-only runtime assertions against loaded
    /// modules, managed assemblies, definitions and Harmony patches.
    /// </summary>
    internal static class DiagnosticChecks
    {
        #region Test Execution

        /// <summary>
        /// Executes all requested diagnostic checks and returns
        /// their individual results.
        /// </summary>
        internal static DiagnosticReport Execute(
            DiagnosticRequest request,
            string dataDirectory)
        {
            var report = new DiagnosticReport
            {
                RunId = request.RunId,
                DataDirectory = dataDirectory
            };

            CaptureLoadedMods(report);

            CaptureLoadedAssemblies(report);

            RunCheck(
                report,
                "Native initialization completed",
                () =>
                {
                    bool passed =
                        PlayDataLoader.Loaded &&
                        StaticConstructorOnStartupUtility.coreStaticAssetsLoaded &&
                        !LongEventHandler.AnyEventNowOrWaiting;

                    return (passed,
                        "Play data, static assets and loading queue checked.");
                });

            RunCheck(
                report,
                "Expected active modules and load order",
                () => CheckModules(request, report));

            foreach (var expectation in request.Assemblies)
            {
                RunCheck(
                    report,
                    "Assembly: " + expectation.Name,
                    () => CheckAssembly(expectation, report));
            }

            foreach (var expectation in request.Definitions)
            {
                RunCheck(
                    report,
                    "Definition: " + expectation.DefName,
                    () => CheckDefinition(expectation));
            }

            foreach (var expectation in request.Patches)
            {
                RunCheck(
                    report,
                    "Harmony: " +
                    expectation.TypeName + "." +
                    expectation.MethodName + " " +
                    expectation.Kind + " " +
                    expectation.PatchAssembly,
                    () => CheckPatch(expectation));
            }

            report.Passed =
                report.Checks.Count > 0 &&
                report.Checks.All(check => check.Passed);

            return report;
        }

        /// <summary>
        /// Executes an individual check without preventing subsequent
        /// checks from running if an exception occurs.
        /// </summary>
        private static void RunCheck(
            DiagnosticReport report,
            string name,
            Func<(bool Passed, string Details)> action)
        {
            try
            {
                var result = action();

                report.Checks.Add(new CheckResult
                {
                    Name = name,
                    Passed = result.Passed,
                    Details = result.Details
                });
            }
            catch (Exception exception)
            {
                report.Checks.Add(new CheckResult
                {
                    Name = name,
                    Passed = false,
                    Details = exception.ToString()
                });
            }
        }

        #endregion

        #region Module Inspection

        private static void CaptureLoadedMods(
            DiagnosticReport report)
        {
            foreach (var mod in
                     LoadedModManager.RunningModsListForReading)
            {
                report.LoadedMods.Add(new LoadedModRecord
                {
                    PackageId = mod.PackageIdPlayerFacing,
                    Name = mod.Name,
                    RootDirectory = mod.RootDir
                });
            }
        }

        private static (bool, string) CheckModules(
            DiagnosticRequest request,
            DiagnosticReport report)
        {
            var expected = request.ExpectedMods.ToArray();

            var actual = report.LoadedMods
                .Select(mod => mod.PackageId)
                .ToArray();

            bool passed = expected.SequenceEqual(
                actual,
                StringComparer.OrdinalIgnoreCase);

            return (
                passed,
                "Expected: " +
                string.Join(", ", expected) +
                Environment.NewLine +
                "Actual: " +
                string.Join(", ", actual));
        }

        #endregion

        #region Assembly Inspection

        private static void CaptureLoadedAssemblies(
            DiagnosticReport report)
        {
            foreach (var assembly in
                     AppDomain.CurrentDomain.GetAssemblies())
            {
                var identity = assembly.GetName();

                report.LoadedAssemblies.Add(
                    new LoadedAssemblyRecord
                    {
                        Name = identity.Name ?? "",
                        Version =
                            identity.Version?.ToString() ?? "",
                        Location = GetAssemblyLocation(assembly)
                    });
            }
        }

        private static string GetAssemblyLocation(
            Assembly assembly)
        {
            if (assembly.IsDynamic)
                return "";

            try
            {
                return assembly.Location ?? "";
            }
            catch (NotSupportedException)
            {
                return "";
            }
        }

        private static (bool, string) CheckAssembly(
            AssemblyExpectation expectation,
            DiagnosticReport report)
        {
            var matches = report.LoadedAssemblies
                .Where(assembly =>
                    string.Equals(
                        assembly.Name,
                        expectation.Name,
                        StringComparison.OrdinalIgnoreCase))
                .ToList();

            if (matches.Count != expectation.ExpectedCount)
            {
                return (
                    false,
                    $"Expected {expectation.ExpectedCount} loaded " +
                    $"assemblies; found {matches.Count}.");
            }

            foreach (var assembly in matches)
            {
                if (!string.IsNullOrWhiteSpace(
                        expectation.Version) &&
                    assembly.Version != expectation.Version)
                {
                    return (
                        false,
                        "Unexpected assembly version: " +
                        assembly.Version);
                }

                if (!string.IsNullOrWhiteSpace(
                        expectation.Sha256))
                {
                    if (string.IsNullOrWhiteSpace(
                            assembly.Location) ||
                        !File.Exists(assembly.Location))
                    {
                        return (
                            false,
                            "Loaded assembly location is unavailable " +
                            "for checksum verification.");
                    }

                    using var stream =
                        File.OpenRead(assembly.Location);

                    assembly.Sha256 = Convert.ToHexString(
                        SHA256.HashData(stream));

                    if (!string.Equals(
                            assembly.Sha256,
                            expectation.Sha256,
                            StringComparison.OrdinalIgnoreCase))
                    {
                        return (
                            false,
                            "Assembly checksum mismatch: " +
                            assembly.Location);
                    }
                }
            }

            return (
                true,
                string.Join(
                    Environment.NewLine,
                    matches.Select(assembly =>
                        assembly.Name + ", Version=" +
                        assembly.Version + " | " +
                        assembly.Location)));
        }

        #endregion

        #region Definition Inspection

        private static (bool, string) CheckDefinition(
            DefinitionExpectation expectation)
        {
            Type defType = ResolveType(
                expectation.TypeName);

            if (!typeof(Def).IsAssignableFrom(defType))
            {
                return (
                    false,
                    "Requested type is not a RimWorld Def.");
            }

            Type databaseType = typeof(DefDatabase<>)
                .MakeGenericType(defType);

            MethodInfo lookup = databaseType.GetMethod(
                "GetNamedSilentFail",
                BindingFlags.Public | BindingFlags.Static,
                binder: null,
                types: new[] { typeof(string) },
                modifiers: null);

            if (lookup == null)
            {
                return (
                    false,
                    "Unable to resolve native definition lookup.");
            }

            object definition = lookup.Invoke(
                null,
                new object[] { expectation.DefName });

            bool present = definition != null;

            return (
                present == expectation.ExpectedPresent,
                $"Expected present: {expectation.ExpectedPresent}; " +
                $"actual present: {present}.");
        }

        #endregion

        #region Harmony Inspection

        private static (bool, string) CheckPatch(
            PatchExpectation expectation)
        {
            MethodInfo target = ResolveTargetMethod(
                expectation);

            var patchInfo = Harmony.GetPatchInfo(target);

            IEnumerable<Patch> patches =
                Array.Empty<Patch>();

            if (patchInfo != null)
            {
                patches = expectation.Kind
                    .ToLowerInvariant() switch
                    {
                        "prefix" => patchInfo.Prefixes,
                        "postfix" => patchInfo.Postfixes,
                        "transpiler" => patchInfo.Transpilers,
                        "finalizer" => patchInfo.Finalizers,
                        _ => throw new InvalidOperationException(
                            "Unsupported Harmony patch kind.")
                    };
            }
            else if (!new[]
                     {
                         "prefix",
                         "postfix",
                         "transpiler",
                         "finalizer"
                     }.Contains(
                         expectation.Kind,
                         StringComparer.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException(
                    "Unsupported Harmony patch kind.");
            }

            var registrations = patches.ToList();

            var matches = registrations
                .Where(patch =>
                    MatchesPatch(patch, expectation))
                .ToList();

            string details =
                $"Target: {target.DeclaringType?.FullName}." +
                $"{target.Name}{Environment.NewLine}" +
                $"Expected count: {expectation.ExpectedCount}" +
                $"{Environment.NewLine}" +
                $"Matching count: {matches.Count}" +
                $"{Environment.NewLine}" +
                "Actual registrations:" +
                Environment.NewLine +
                string.Join(
                    Environment.NewLine,
                    registrations.Select(DescribePatch));

            return (
                matches.Count == expectation.ExpectedCount,
                details);
        }

        private static bool MatchesPatch(
            Patch patch,
            PatchExpectation expectation)
        {
            if (!string.IsNullOrWhiteSpace(
                    expectation.Owner) &&
                !string.Equals(
                    patch.owner,
                    expectation.Owner,
                    StringComparison.Ordinal))
            {
                return false;
            }

            string assemblyName =
                patch.PatchMethod?.DeclaringType?
                    .Assembly.GetName().Name ?? "";

            if (!string.IsNullOrWhiteSpace(
                    expectation.PatchAssembly) &&
                !string.Equals(
                    assemblyName,
                    expectation.PatchAssembly,
                    StringComparison.OrdinalIgnoreCase))
            {
                return false;
            }

            return true;
        }

        private static string DescribePatch(Patch patch)
        {
            MethodInfo method = patch.PatchMethod;

            return
                $"Owner={patch.owner}; " +
                $"Assembly={method?.DeclaringType?.Assembly.GetName().Name}; " +
                $"Method={method?.DeclaringType?.FullName}.{method?.Name}";
        }

        private static MethodInfo ResolveTargetMethod(
            PatchExpectation expectation)
        {
            Type type = ResolveType(
                expectation.TypeName);

            Type[] parameterTypes =
                expectation.ParameterTypes
                    .Select(ResolveType)
                    .ToArray();

            const BindingFlags flags =
                BindingFlags.Public |
                BindingFlags.NonPublic |
                BindingFlags.Instance |
                BindingFlags.Static;

            var matches = type.GetMethods(flags)
                .Where(method =>
                    method.Name == expectation.MethodName &&
                    method.GetParameters()
                        .Select(parameter =>
                            parameter.ParameterType)
                        .SequenceEqual(parameterTypes))
                .ToArray();

            if (matches.Length != 1)
            {
                throw new InvalidOperationException(
                    "Expected exactly one native method matching " +
                    expectation.TypeName + "." +
                    expectation.MethodName +
                    "; found " + matches.Length + ".");
            }

            return matches[0];
        }

        #endregion

        #region Type Resolution

        /// <summary>
        /// Resolves a fully qualified CLR type name, including
        /// by-reference parameter types.
        /// </summary>
        private static Type ResolveType(string typeName)
        {
            if (typeName.EndsWith(
                    "&",
                    StringComparison.Ordinal))
            {
                return ResolveType(
                    typeName[..^1]).MakeByRefType();
            }

            Type type = AccessTools.TypeByName(typeName);

            if (type == null)
            {
                throw new InvalidOperationException(
                    "Unable to resolve runtime type: " +
                    typeName);
            }

            return type;
        }

        #endregion
    }
}
