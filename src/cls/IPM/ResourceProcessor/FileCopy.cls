Include %IPM.Formatting

Class %IPM.ResourceProcessor.FileCopy Extends %IPM.ResourceProcessor.Abstract
{

/// Description of resource processor class (shown in UI)
Parameter DESCRIPTION As STRING = "Copies the specified directory or file  (the resource name) to a specific target location (InstallDirectory) during the Activate phase.";

/// Comma-separated list of resource attribute names that this processor uses
Parameter ATTRIBUTES As STRING = "Name,InstallDirectory,Overlay,CSPApplication,Defer,KeepOnUninstall";

Property Name As %String(MAXLEN = "") [ Aliases = {SourceDirectory} ];

/// Path to which the directory or file (a full filename, in that case) should be copied upon installation; may contain expressions.
Property InstallDirectory As %String(MAXLEN = "") [ Aliases = {Target,Dest}, Required ];

/// If true, the files should be added to the target location (rather than fully replacing it, causing other files there to be deleted)
/// Relevant for directories only.
Property Overlay As %Boolean;

/// Optional hint to source control class: which CSP application path do these files map to?
/// For use cases where the CSPApplication resource processor is too heavy-handed - e.g., /csp/xslt
/// Of course, this is only relevant for files that need to be copied to a CSP application.
/// Note that this may be a full CSP file path, not only the name of a CSP application.
Property CSPApplication As %String(MAXLEN = "");

/// If true, the files will be copied at the end of the Activate phase rather than at the beginning.
/// The default is to copy the files at the beginning of the Activate phase.
/// Use this for build artifacts.
Property Defer As %Boolean [ InitialExpression = 0 ];

/// If true, the copied file or directory is left in place when the module is uninstalled or cleaned.
/// Use this for files that other modules may also expect at the target, since IPM does not track
/// which module a shared file belongs to. Files this module alone uses can go in a separate resource
/// without this flag, so they are still removed. Install still clears a directory target unless
/// Overlay is set, so set both for a shared directory.
Property KeepOnUninstall As %Boolean [ InitialExpression = 0 ];

Method OnBeforePhase(
	pPhase As %String,
	ByRef pParams) As %Status
{
    set tVerbose = $get(pParams("Verbose"))
    // Default implementation: call %ValidateObject to validate attributes
    set tSC = $$$OK
    try {
        set tSC = ##super(pPhase,.pParams)
        if $$$ISERR(tSC) {
            quit
        }

        if (pPhase = "Activate") && (..InstallDirectory '= "") && ('..Defer) {
            set tSource = ..GetSource()
            set tTarget = ..InstallDirectory
            do ##class(%IPM.Utils.File).WarnIfInInstallDirectory(tTarget, ..ResourceReference)
            set tSC = ..DoCopy(tSource, tTarget, .pParams)
            if $$$ISERR(tSC) {
                quit
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method OnAfterPhase(
	pPhase As %String,
	ByRef pParams) As %Status
{
    set tVerbose = $get(pParams("Verbose"))
    set tSC = $$$OK
    try {
        set tSC = ##super(pPhase,.pParams)
        if $$$ISERR(tSC) {
            quit
        }

        if (pPhase = "Activate") && (..InstallDirectory '= "") && (..Defer) {
            set tSource = ..GetSource()
            set tTarget = ..InstallDirectory
            do ##class(%IPM.Utils.File).WarnIfInInstallDirectory(tTarget, ..ResourceReference)
            set tSC = ..DoCopy(tSource, tTarget, .pParams)
            if $$$ISERR(tSC) {
                quit
            }
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method OnBeforeArtifact(
	pExportDirectory As %String,
	pWorkingDirectory As %String,
	ByRef pParams) As %Status
{
    set tSC = $$$OK
    try {
        if (pExportDirectory = pWorkingDirectory) {
            quit
        }

        write !,"[OnBeforeArtifact] "_..ResourceReference.Name
        if '..ResourceReference.Deploy {
            set tSC = ##class(%IPM.Utils.File).CopyDir(
                pExportDirectory_..ResourceReference.Name,
                pWorkingDirectory_..ResourceReference.Name)
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

/// Runs before the target directory exists, so file targets are split and joined as strings:
/// %File.NormalizeFilename(name, dir) returns "" when dir is missing, and
/// %File.ParentDirectoryName(file) returns "" when the file exists.
/// Throws if a target still comes out "", which would resolve to the process's current directory.
Method NormalizeNames(
	ByRef pSource As %String,
	ByRef pTarget As %String,
	Output pTargetDir,
	Output pAsFile As %Boolean)
{
    set originalTarget = pTarget
    set pAsFile = 0
    set normalizedSourceDir = ##class(%File).NormalizeDirectory(pSource)
    if ("\/"[$extract(pSource, *))
        || ((normalizedSourceDir'="")
        && ##class(%File).DirectoryExists(normalizedSourceDir)) {
        set pSource = normalizedSourceDir
        set pTarget = ##class(%File).NormalizeDirectory(pTarget)
        set pTargetDir = pTarget
    } else {
        set pAsFile = 1
        set pSource = ##class(%File).NormalizeFilename(pSource)
        if ("\/"[$extract(pTarget, *)) {
            set pTargetDir = ##class(%File).NormalizeDirectory(pTarget)
            set pTarget = $select(pTargetDir = "": "", 1: ##class(%File).Construct(pTargetDir, ##class(%File).GetFilename(pSource)))
        } else {
            set pTarget = ##class(%File).NormalizeFilename(pTarget)
            set pTargetDir = $select(pTarget = "": "", 1: ##class(%File).GetDirectory(pTarget))
        }
    }
    if (pTarget = "") || (pTargetDir = "") {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Could not resolve FileCopy target: " _ originalTarget))
    }
}

/// Prefixes the path to the module root if it does not start with a $ variable
Method GetSource()
{
    set relativeSource = ..GetRelativeSource()
    if relativeSource = "" {
        return $case(..SourceDirectory,
            "": ..ResourceReference.Module.Root _ ..ResourceReference.Name,
            : ..SourceDirectory
        )
    }
    return ..ResourceReference.Module.Root _ relativeSource
}

/// Returns the source path relative to the module root, or "" if SourceDirectory is an expression.
Method GetRelativeSource() As %String [ Private ]
{
    set prefix = $extract(..ResourceReference.Attributes.GetAt("SourceDirectory"), 1, 2)
    if (prefix = "{$") || (prefix = "${") {
        return ""
    }
    return $case(..SourceDirectory, "": ..ResourceReference.Name, : ..SourceDirectory)
}

/// Stages what <method>GetSource</method> reads. An expression SourceDirectory resolves outside the
/// module root on the installing system, so nothing is staged for it.
Method OnStageForDatabasePackage(
	targetDir As %String,
	ByRef params) As %Status
{
    set sc = $$$OK
    try {
        set relativeSource = ..GetRelativeSource()
        if relativeSource '= "" {
            do ##class(%IPM.Utils.File).StageResourceFile(..ResourceReference.Name, ..GetSource(), ##class(%File).Construct(targetDir, relativeSource))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

Method DoCopy(
	tSource,
	tTarget,
	pParams)
{
    set tVerbose = $get(pParams("Verbose"))
    set tSC = $$$OK
    try {
        do ..NormalizeNames(.tSource, .tTarget, .tTargetDir, .copyAsFile)

        if '##class(%File).DirectoryExists(tTargetDir) {
            set tSC = ##class(%IPM.Utils.File).CreateDirectoryChain(tTargetDir)
            if $$$ISERR(tSC) {
                quit
            }
        }

        write:tVerbose !,"Copying ",tSource," to ",tTarget
        if (copyAsFile) {
            if '##class(%File).Exists(tSource) {
                set tSC = $$$ERROR($$$GeneralError, "Source file does not exist: "_tSource)
                quit
            }
            if '##class(%File).CopyFile(tSource, tTarget, 1, .return) {
                set tSC = $$$ERROR($$$GeneralError, "File not copied: " _ return)
                quit
            }
        } else {
            write:tVerbose " as directory "
            set deleteFirst = '..Overlay
            if deleteFirst && ##class(%IPM.Utils.File).IsProtectedDirectory(tTarget) {
                write !, $$$FormattedLine($$$Yellow, "WARNING: "_tTarget_" is a protected IRIS or IPM directory. Copying into it without clearing it first.")
                set deleteFirst = 0
            }
            set tSC = ##class(%IPM.Utils.File).CopyDir(tSource,tTarget,deleteFirst)
        }
    } catch e {
        set tSC = e.AsStatus()
    }
    quit tSC
}

Method OnExportItem(
	pFullExportPath As %String,
	pItemName As %String,
	ByRef pItemParams,
	ByRef pParams,
	Output pItemHandled As %Boolean = 0) As %Status
{
    set tVerbose = $get(pParams("Verbose"))
    set pItemHandled = 1
    set tSource = ..GetSource()
    set tTarget = pParams("ModuleExportPath")
    quit ..DoCopy(tSource, tTarget, .pParams)
}

Method OnPhase(
	pPhase As %String,
	ByRef pParams,
	Output pResourceHandled As %Boolean = 0) As %Status
{
    set tVerbose = $get(pParams("Verbose"))
    if (pPhase = "Clean") {
        set pResourceHandled = 1
        set tSource = ..ResourceReference.Module.Root _ ..Name
        set tTarget = ..InstallDirectory
        do ..NormalizeNames(.tSource, .tTarget, .tTargetDir, .copyAsFile)
        if ..KeepOnUninstall {
            write:tVerbose !,"Keeping ",tTarget
            return $$$OK
        }
        if 'copyAsFile {
            if ##class(%IPM.Utils.File).IsProtectedDirectory(tTarget) {
                write !, $$$FormattedLine($$$Yellow, "WARNING: "_tTarget_" is a protected IRIS or IPM directory. Leaving it in place.")
                return $$$OK
            }
            if ##class(%IPM.Utils.File).DirectoriesOverlap(tSource, tTarget) {
                write !, $$$FormattedLine($$$Yellow, "WARNING: "_tTarget_" overlaps this resource's source "_tSource_". Leaving it in place.")
                return $$$OK
            }
        }
        write:tVerbose !,"Deleting ",tTarget
        if copyAsFile {
            do ##class(%File).Delete(tTarget)
        } else {
            do ##class(%File).RemoveDirectoryTree(tTarget)
        }
    }
    quit $$$OK
}

}
