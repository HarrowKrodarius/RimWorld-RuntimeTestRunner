// GrimWorld external development tools
// Author: Harrow Krodarius

using System.Collections.Generic;

namespace GrimWorld.RuntimeDiagnostics
{
    #region Test Request

    /// <summary>
    /// Defines a single isolated runtime test request.
    /// </summary>
    public sealed class DiagnosticRequest
    {
        public int SchemaVersion { get; set; } = 1;

        public string RunId { get; set; } = "";

        public string ExpectedDataDirectory { get; set; } = "";

        public bool ShutdownAfterTest { get; set; } = true;

        public List<string> ExpectedMods { get; set; } = new();

        public List<AssemblyExpectation> Assemblies { get; set; } = new();

        public List<DefinitionExpectation> Definitions { get; set; } = new();

        public List<PatchExpectation> Patches { get; set; } = new();
    }

    /// <summary>
    /// Describes an expected loaded managed assembly.
    /// </summary>
    public sealed class AssemblyExpectation
    {
        public string Name { get; set; } = "";

        public string Version { get; set; } = "";

        public string Sha256 { get; set; } = "";

        public int ExpectedCount { get; set; } = 1;
    }

    /// <summary>
    /// Describes an expected native RimWorld definition.
    /// </summary>
    public sealed class DefinitionExpectation
    {
        public string TypeName { get; set; } = "";

        public string DefName { get; set; } = "";

        public bool ExpectedPresent { get; set; } = true;
    }

    /// <summary>
    /// Describes an expected Harmony registration on a native method.
    /// </summary>
    public sealed class PatchExpectation
    {
        public string TypeName { get; set; } = "";

        public string MethodName { get; set; } = "";

        public List<string> ParameterTypes { get; set; } = new();

        public string Kind { get; set; } = "";

        public string Owner { get; set; } = "";

        public string PatchAssembly { get; set; } = "";

        public int ExpectedCount { get; set; } = 1;
    }

    #endregion

    #region Test Results

    /// <summary>
    /// Contains the complete in-game diagnostic result.
    /// </summary>
    public sealed class DiagnosticReport
    {
        public int SchemaVersion { get; set; } = 1;

        public string RunId { get; set; } = "";

        public string DataDirectory { get; set; } = "";

        public string CompletedUtc { get; set; } = "";

        public bool Passed { get; set; }

        public List<LoadedModRecord> LoadedMods { get; set; } = new();

        public List<LoadedAssemblyRecord> LoadedAssemblies { get; set; } = new();

        public List<CheckResult> Checks { get; set; } = new();
    }

    /// <summary>
    /// Records a module loaded by RimWorld.
    /// </summary>
    public sealed class LoadedModRecord
    {
        public string PackageId { get; set; } = "";

        public string Name { get; set; } = "";

        public string RootDirectory { get; set; } = "";
    }

    /// <summary>
    /// Records the identity and location of a managed assembly.
    /// </summary>
    public sealed class LoadedAssemblyRecord
    {
        public string Name { get; set; } = "";

        public string Version { get; set; } = "";

        public string Location { get; set; } = "";

        public string Sha256 { get; set; } = "";
    }

    /// <summary>
    /// Records the outcome of an individual diagnostic check.
    /// </summary>
    public sealed class CheckResult
    {
        public string Name { get; set; } = "";

        public bool Passed { get; set; }

        public string Details { get; set; } = "";
    }

    #endregion
}
