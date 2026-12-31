Include (%IPM.Common, %IPM.Formatting)

/// Resource processor class to be used to obtain one file from JFrog Artifactory and copy it, unextracted, to a given path. <br />
/// Activate downloads the file each time. A package exported from the module bundles it in /&lt;module root&gt;/&lt;resource name&gt;/,
/// so installing the package places the file without a download. <br />
/// Finding the file works as in <class>%IPM.ResourceProcessor.ArtifactoryTarball</class>, with the settings <class>%IPM.Utils.Artifactory</class> describes.
/// <example language="xml">
/// <Resource Name="/.testdata/sample" ProcessorClass="ArtifactoryFile">
///   <Attribute Name="InstallFile">{$root}tests/_data/sample.json</Attribute>
///   <Attribute Name="Filter">{"repo": "generic-local", "path": "my-module/sample/1.0.0", "name": "sample.json"}</Attribute>
/// </Resource>
/// </example>
Class %IPM.ResourceProcessor.ArtifactoryFile Extends %IPM.ResourceProcessor.AbstractArtifactory
{

/// Description of resource processor class (shown in UI).
Parameter DESCRIPTION As STRING = "Retrieves a file from an external repository and copies it to the desired location.";

/// Comma-separated list of resource attribute names that this processor uses.
Parameter ATTRIBUTES As STRING = "InstallFile,Filter";

/// Full path, including the file name, to which the file is copied upon activation; may contain expressions.
Property InstallFile As %String(MAXLEN = "") [ Required ];

Method OnAfterPhase(
	phase As %String,
	ByRef params) As %Status
{
    #dim ex As %Exception.AbstractException
    set sc = $$$OK
    set downloadedFile = ""
    try {
        if (phase = "Activate") {
            set verbose = $get(params("Verbose"), 0)
            set sourceFile = ..GetBundledFile()
            if (sourceFile = "") {
                set (sourceFile, downloadedFile) = ..Download(.params)
            } elseif (verbose) {
                write !, "Using the file the package bundles at "_sourceFile
            }
            // In developer mode, a skipped download leaves nothing to copy.
            if (sourceFile '= "") {
                do ##class(%IPM.Utils.File).WarnIfInInstallDirectory(..InstallFile, ..ResourceReference)
                do ..CopyFile(sourceFile, ..InstallFile, verbose)
            }
            set ..Placed = 1
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    do ..RemoveDownload(downloadedFile)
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
    set downloadedFile = ""
    try {
        set verbose = $get(params("Verbose"), 0)
        set (sourceFile, downloadedFile) = ..Download(.params)
        // A skipped download re-exports the file of an installed package.
        if (sourceFile = "") {
            set sourceFile = ..GetBundledFile()
        }
        if (sourceFile = "") {
            $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("No file to export for resource %1, because developer mode skipped its download. Set the Artifactory server with -DArtifactory.Server or ARTI_SERVER.", ..ResourceReference.Name)))
        }
        set exportFile = ##class(%File).NormalizeDirectory(params("ModuleExportPath"))_##class(%File).GetFilename(sourceFile)
        do ..CopyFile(sourceFile, exportFile, verbose)
        set itemHandled = 1
    } catch ex {
        set sc = ex.AsStatus()
    }
    do ..RemoveDownload(downloadedFile)
    return sc
}

/// Returns the one file in the folder an exported package bundles, or "" if there is none.
Method GetBundledFile() As %String [ Internal ]
{
    set bundleDirectory = ..GetBundleDirectory()
    if '##class(%File).DirectoryExists(bundleDirectory) {
        return ""
    }
    set files = ""
    set resultSet = ##class(%File).FileSetFunc(bundleDirectory, "*")
    $$$ThrowSQLIfError(resultSet.%SQLCODE, resultSet.%Message)
    while resultSet.%Next(.sc) {
        if (resultSet.%Get("Type") = "F") {
            set files = files _ $listbuild(resultSet.%Get("Name"))
        }
    }
    $$$ThrowOnError(sc)
    $$$ThrowSQLIfError(resultSet.%SQLCODE, resultSet.%Message)
    if ($listlength(files) > 1) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Expected one file in %1 but found %2", bundleDirectory, $listlength(files))))
    }
    return $listget(files, 1)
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
    if '##class(%File).CopyFile(source, target, 1, .errorCode) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, $$$FormatText("Failed to copy %1 to %2, system error code: %3", source, target, errorCode)))
    }
    if (verbose) {
        write !, "Copy Succeeded."
    }
}

}
