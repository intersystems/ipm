Include (%IPM.Common, %IPM.Formatting)

/// Resource processor class to be used to obtain one file from JFrog Artifactory and copy it, unextracted, to a given path. <br />
/// The file is staged in /&lt;module root&gt;/&lt;resource name&gt;/ and verified against the sha256 Artifactory reports for it.
/// A package exported from the module bundles that folder, so installing the package places the file without a download. <br />
/// Finding the file works as in <class>%IPM.ResourceProcessor.ArtifactoryTarball</class>, with the same environment variables.
/// <example language="xml">
/// <Resource Name="/.testdata/sample" ProcessorClass="ArtifactoryFile">
///   <Attribute Name="InstallFile">{$root}tests/_data/sample.json</Attribute>
///   <Attribute Name="Filter">{"repo": "generic-local", "path": "my-module/sample/1.0.0", "name": "sample.json"}</Attribute>
/// </Resource>
/// </example>
Class %IPM.ResourceProcessor.ArtifactoryFile Extends %IPM.ResourceProcessor.Abstract
{

/// Description of resource processor class (shown in UI).
Parameter DESCRIPTION As STRING = "Retrieves a file from an external repository and copies it to the desired location.";

/// Comma-separated list of resource attribute names that this processor uses.
Parameter ATTRIBUTES As STRING = "InstallFile,Filter";

/// Full path, including the file name, to which the file is copied upon activation; may contain expressions.
Property InstallFile As %String(MAXLEN = "") [ Required ];

/// As JSON, the filter used to find the file, with the same syntax as the
/// <property>Filter</property> of <class>%IPM.ResourceProcessor.ArtifactoryTarball</class>.
Property Filter As %String(MAXLEN = "");

/// Finds and downloads the file. Unit tests replace it with a mock.
Property Client As %IPM.Utils.Artifactory [ Internal ];

Method OnAfterPhase(
	phase As %String,
	ByRef params) As %Status
{
    #dim ex As %Exception.AbstractException
    set sc = $$$OK
    try {
        if (phase = "Activate") {
            set verbose = $get(params("Verbose"), 0)
            set stagedFile = ..GetStagedFile()
            if (stagedFile = "") {
                if (verbose) {
                    write !, "No file found in "_..GetStagingDirectory()_", will now download it from artifactory."
                }
                set stagedFile = ..DownloadFile(.params)
            } elseif (verbose) {
                write !, "File found at "_stagedFile_". Will use that instead of downloading a new one."
            }
            // In developer mode, a failed download leaves nothing to copy.
            if (stagedFile '= "") {
                do ##class(%IPM.Utils.File).WarnIfInInstallDirectory(..InstallFile, ..ResourceReference)
                do ..CopyFile(stagedFile, ..InstallFile, verbose)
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
        set verbose = $get(params("Verbose"), 0)
        set stagedFile = ..DownloadFile(.params)
        if (stagedFile = "") {
            set stagedFile = ..GetStagedFile()
        }
        if (stagedFile = "") {
            $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("No file to export for resource %1", ..ResourceReference.Name)))
        }
        set exportFile = ##class(%File).NormalizeDirectory(params("ModuleExportPath"))_##class(%File).GetFilename(stagedFile)
        do ..CopyFile(stagedFile, exportFile, verbose)
        set itemHandled = 1
    } catch ex {
        set sc = ex.AsStatus()
    }
    return sc
}

/// Downloads the file into the staging directory, replacing what it held, and returns the staged file's path.
/// Returns "" when developer mode skips the download.
Method DownloadFile(ByRef params) As %String [ Internal, Private ]
{
    set developerMode = $get(params("DeveloperMode"), ..ResourceReference.Module.DeveloperMode)
    set verbose = $get(params("Verbose"), 0)

    set downloadedFile = ..GetClient().Download(..Filter, ..ResourceReference.Name, developerMode, verbose, 1)
    if (downloadedFile = "") {
        return ""
    }

    set stagingDirectory = ..GetStagingDirectory()
    if ##class(%File).DirectoryExists(stagingDirectory) && '##class(%File).RemoveDirectoryTree(stagingDirectory) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Failed to empty directory: "_stagingDirectory))
    }
    set stagedFile = stagingDirectory_##class(%File).GetFilename(downloadedFile)
    do ..CopyFile(downloadedFile, stagedFile, verbose)
    return stagedFile
}

/// Returns the one file in the staging directory, or "" if there is none.
Method GetStagedFile() As %String [ Internal ]
{
    set stagingDirectory = ..GetStagingDirectory()
    if '##class(%File).DirectoryExists(stagingDirectory) {
        return ""
    }
    set files = ""
    set resultSet = ##class(%File).FileSetFunc(stagingDirectory, "*")
    while resultSet.%Next() {
        if (resultSet.%Get("Type") = "F") {
            set files = files _ $listbuild(resultSet.%Get("Name"))
        }
    }
    if ($listlength(files) > 1) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Expected one file in %1 but found %2", stagingDirectory, $listlength(files))))
    }
    return $listget(files, 1)
}

Method GetStagingDirectory() As %String [ Internal ]
{
    return ##class(%File).NormalizeDirectory(..ResourceReference.Module.Root_..ResourceReference.Name)
}

/// Copies <var>source</var> to <var>target</var>, creating the target's directory and replacing a file already there.
ClassMethod CopyFile(
	source As %String,
	target As %String,
	verbose As %Boolean = 0) [ Internal, Private ]
{
    if (verbose) {
        write !, "Going to copy "_source_" to "_target
        if ##class(%File).Exists(target) {
            write !, $$$FormattedLine($$$Yellow, "WARNING: "_target_" exists and will be overwritten by this action.")
        }
    }
    set targetDirectory = ##class(%File).GetDirectory(target)
    if '##class(%File).DirectoryExists(targetDirectory) {
        $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(targetDirectory))
    }
    if '##class(%File).CopyFile(source, target, 1, .return) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Failed to copy %1 to %2, system error code: %3", source, target, return)))
    }
    if (verbose) {
        write !, "Copy Succeeded."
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
