Include (%IPM.Common, %IPM.Formatting)

/// Resource processor class to be used to obtain an artifact from an external repository via an HTTP request
/// and unpack that artifact into given directories. <br />
/// This is currently programmed to work exclusively with JFrog Artifactory but the core logic can be extended
/// to any other artifact repository if needed. <br />
Class %IPM.ResourceProcessor.ArtifactoryTarball Extends %IPM.ResourceProcessor.AbstractArtifactory
{

/// Description of resource processor class (shown in UI).
Parameter DESCRIPTION As STRING = "Retrieves a build artifact from an external repository and unpacks it into the desired location(s).";

/// Comma-separated list of resource attribute names that this processor uses.
Parameter ATTRIBUTES As STRING = "InstallDirectory,Overlay,Filter";

/// Path to which the artifact should be unpacked upon activation; may contain expressions.
Property InstallDirectory As %String(MAXLEN = "") [ Aliases = {Target,Dest}, Required ];

/// If true, the unpacked files are added to <property>InstallDirectory</property>, replacing files of the same name,
/// rather than fully replacing it, which deletes the other files there.
Property Overlay As %Boolean [ InitialExpression = 0 ];

Method OnAfterPhase(
	phase As %String,
	ByRef params) As %Status
{
    #dim ex As %Exception.AbstractException
    set sc = $$$OK
    set extractDirectory = ""
    try {
        if (phase = "Activate") {
            set verbose = $get(params("Verbose"), 0)
            set sourceDirectory = ..GetBundleDirectory()
            if ##class(%File).DirectoryExists(sourceDirectory) {
                if (verbose) {
                    write !, "Using the artifact the package bundles at "_sourceDirectory
                }
            } else {
                set (sourceDirectory, extractDirectory) = ..DownloadArtifact(.params)
            }
            // In developer mode, a skipped download leaves nothing to copy.
            if (sourceDirectory '= "") {
                if (verbose) {
                    write !, "Going to copy extracted contents from "_sourceDirectory_" to "_..InstallDirectory
                }
                do ##class(%IPM.Utils.File).WarnIfInInstallDirectory(..InstallDirectory, ..ResourceReference)
                do ..ClearInstallDirectory(sourceDirectory, verbose)
                $$$ThrowOnError(##class(%IPM.Utils.File).CopyDir(sourceDirectory, ..InstallDirectory, '..Overlay))
                if (verbose) {
                    write !, "Copy Succeeded."
                }
            }
            set ..Placed = 1
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    do ..RemoveExtract(extractDirectory)
    quit sc
}

Method OnExportItem(
	fullExportPath As %String,
	itemName As %String,
	ByRef itemParams,
	ByRef params,
	Output itemHandled As %Boolean = 0) As %Status
{
    set sc = $$$OK
    set extractDirectory = ""
    try {
        set verbose = $get(params("Verbose"), 0)
        set (sourceDirectory, extractDirectory) = ..DownloadArtifact(.params)
        // A skipped download re-exports the artifact of an installed package.
        if (sourceDirectory = "") && ##class(%File).DirectoryExists(..GetBundleDirectory()) {
            set sourceDirectory = ..GetBundleDirectory()
        }
        if (sourceDirectory = "") {
            $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("No artifact to export for resource %1, because developer mode skipped its download. Set the Artifactory server with -DArtifactory.Server or ARTI_SERVER.", ..ResourceReference.Name)))
        }
        set exportPath = params("ModuleExportPath")
        if (verbose) {
            write !, "Going to copy extracted contents from "_sourceDirectory_" to "_exportPath
        }
        $$$ThrowOnError(##class(%IPM.Utils.File).CopyDir(sourceDirectory, exportPath, 1))
        set itemHandled = 1
        if (verbose) {
            write !, "Copy Succeeded."
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    do ..RemoveExtract(extractDirectory)
    return sc
}

/// Unless <property>Overlay</property> is set, removes <property>InstallDirectory</property> so the artifact replaces it.
/// A protected IRIS or IPM directory is copied into without clearing it.
Method ClearInstallDirectory(
	sourceDirectory As %String,
	verbose As %Boolean) [ Internal, Private ]
{
    if (..Overlay) || ('##class(%File).DirectoryExists(..InstallDirectory)) {
        return
    }
    if ##class(%IPM.Utils.File).IsProtectedDirectory(..InstallDirectory) {
        write !, $$$FormattedLine($$$Yellow, "WARNING: "_..InstallDirectory_" is a protected IRIS or IPM directory. Copying into it without clearing it first.")
        return
    }
    if ##class(%IPM.Utils.File).DirectoriesOverlap(sourceDirectory, ..InstallDirectory) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Source %1 and target %2 are the same directory or one contains the other", sourceDirectory, ..InstallDirectory)))
    }
    if (verbose) {
        write !, "Clearing "_..InstallDirectory
    }
    $$$ThrowOnError(##class(%IPM.Utils.File).RemoveDirectoryTree(..InstallDirectory))
}

/// Downloads the artifact and unpacks it into a new temporary folder, which it returns,
/// or returns "" if developer mode skips the download.
Method DownloadArtifact(ByRef params) As %String [ Internal, Private ]
{
    set verbose = $get(params("Verbose"), 0)
    set artifactTarPath = ..Download(.params)
    if (artifactTarPath = "") {
        return ""
    }
    set extractDirectory = ""
    try {
        set extractDirectory = ##class(%IPM.Utils.File).CreateTempDirectory()
        if (verbose) {
            write !, "Going to extract contents from "_artifactTarPath_" to "_extractDirectory
        }
        $$$ThrowOnError(##class(%IPM.General.Archive).Extract(artifactTarPath, extractDirectory))
        if (verbose) {
            write !, "Extract Succeeded."
        }
    } catch ex {
        do ..RemoveExtract(extractDirectory)
        do ..RemoveDownload(artifactTarPath)
        throw ex
    }
    do ..RemoveDownload(artifactTarPath)
    return extractDirectory
}

/// Removes a folder <method>DownloadArtifact</method> returned.
ClassMethod RemoveExtract(extractDirectory As %String) [ Internal, Private ]
{
    if (extractDirectory '= "") {
        // A temporary folder left behind is harmless, so a failed removal is not an error.
        do ##class(%File).RemoveDirectoryTree(extractDirectory)
    }
}

}
