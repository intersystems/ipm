Include (%IPM.Common, %IPM.Formatting)

/// Resource processor class to be used to obtain an artifact from an external repository via an HTTP request
/// and unpack that artifact into given directories. <br />
/// This is currently programmed to work exclusively with JFrog Artifactory but the core logic can be extended
/// to any other artifact repository if needed. <br />
Class %IPM.ResourceProcessor.ArtifactoryTarball Extends %IPM.ResourceProcessor.Abstract
{

/// Description of resource processor class (shown in UI).
Parameter DESCRIPTION As STRING = "Retrieves a build artifact from an external repository and unpacks it into the desired location(s).";

/// Comma-separated list of resource attribute names that this processor uses.
Parameter ATTRIBUTES As STRING = "InstallDirectory,Filter";

/// Path to which the artifact should be unpacked upon activation; may contain expressions.
Property InstallDirectory As %String(MAXLEN = "") [ Aliases = {Target,Dest}, Required ];

/// As JSON, the contents of the filter to be used in the items.find() query in JFrog Artifactory
/// For more details on specific values, visit <a href="https://jfrog.com/help/r/jfrog-artifactory-documentation/artifactory-query-language" target="_blank">JFrog AQL Documentation</a>
/// Without credentials, the filter may only use <code>repo</code>, <code>name</code>, <code>path</code>,
/// <code>type</code> and <code>@property</code> keys, with <code>$eq</code> (or <code>$match</code> for name and path), and must set a name or a property.
Property Filter As %String(MAXLEN = "");

/// Finds and downloads the artifact. Unit tests replace it with a mock.
Property Client As %IPM.Utils.Artifactory [ Internal ];

Method OnAfterPhase(
	phase As %String,
	ByRef params) As %Status
{
    #dim ex As %Exception.AbstractException
    set sc = $$$OK
    try {
        if (phase = "Activate") {
            set verbose  = $get(params("Verbose"),0)
            // If install directory exists, use that
            // Else, download from artifactory
            set downloadDirectory = ##class(%File).NormalizeDirectory(..ResourceReference.Module.Root_..ResourceReference.Name)
            if '##class(%File).DirectoryExists(downloadDirectory) {
                if (verbose) {
                    write !, "No artifact found in "_downloadDirectory_", will now download it from artifactory."
                }
                do ..DownloadArtifact(.params)
            } else {
                if (verbose) {
                    write !, "Artifact found in "_downloadDirectory_". Will use that instead of downloading a new one."
                }
            }
            // Check that an artifact was downloaded in DownloadArtifact(). If so, copy contents over to the final destination
            if ##class(%File).DirectoryExists(downloadDirectory) {
                // copy everything from /<module root>/<resource name>/ into the final destination
                // overwrite existing files if there are any in destination dir
                if (verbose) {
                    write !, "Going to copy extracted contents from "_downloadDirectory_" to "_..InstallDirectory
                    if ##class(%File).DirectoryExists(..InstallDirectory) {
                        write !, $$$FormattedLine($$$Yellow, "WARNING: "_..InstallDirectory_" has contents which will be overwritten by this action.")
                    }
                }
                do ##class(%IPM.Utils.File).WarnIfInInstallDirectory(..InstallDirectory, ..ResourceReference)
                // Copy contents over with pDeleteBeforeCopy = 1
                if '##class(%File).CopyDir(downloadDirectory, ..InstallDirectory, 1, , 1) {
                    $$$ThrowStatus($$$ERROR($$$GeneralError, "Failed to copy to directory: "_..InstallDirectory))
                }
                if (verbose) {
                    write !, "Copy Succeeded."
                }
            }
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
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
    try {
        do ..DownloadArtifact(.params)
        set downloadDirectory = ##class(%File).NormalizeDirectory(..ResourceReference.Module.Root_..ResourceReference.Name)
        set exportPath = params("ModuleExportPath")
        set verbose  = $get(params("Verbose"),0)
        if (verbose) {
            write !, "Going to copy extracted contents from "_downloadDirectory_" to "_exportPath
        }
        // Copy contents over to package directory with pDeleteBeforeCopy = 1
        if '##class(%File).CopyDir(downloadDirectory, exportPath, 1, , 1) {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Failed to copy to directory: "_exportPath))
        }
        set itemHandled = 1
        if (verbose) {
            write !, "Copy Succeeded."
        }
    } catch (ex) {
        set sc = ex.AsStatus()
    }
    return sc
}

/// Downloads the artifact, then untars its contents
/// into a directory defined by /<module root>/<resource name>/
Method DownloadArtifact(ByRef params) [ Internal, Private ]
{
    set developerMode = $get(params("DeveloperMode"), ..ResourceReference.Module.DeveloperMode)
    set verbose  = $get(params("Verbose"),0)
    set downloadDirectory = ##class(%File).NormalizeDirectory(..ResourceReference.Module.Root_..ResourceReference.Name)

    set artifactTarPath = ..GetClient().Download(..Filter, ..ResourceReference.Name, developerMode, verbose)
    if (artifactTarPath = "") {
        quit
    }

    // Unpack artifact in temp location (so that if anything goes wrong, the true destination does not get affected)
    // and copy artifact to destination
    if (verbose) {
        write !, "Going to extract contents from "_artifactTarPath_" to "_downloadDirectory
    }
    $$$ThrowOnError(##class(%IPM.General.Archive).Extract(artifactTarPath, downloadDirectory))
    if (verbose) {
        write !, "Extract Succeeded."
    }
}

Method GetClient() As %IPM.Utils.Artifactory [ Internal ]
{
    if '$isobject(..Client) {
        set ..Client = ##class(%IPM.Utils.Artifactory).%New()
    }
    return ..Client
}

}
