Class Test.PM.Integration.ArtifactoryExport Extends Test.PM.Integration.Base
{

/// The module's source has no copy of its artifact, as after its files move to Artifactory.
/// With no server set, a developer-mode load skips the download, so the package command must
/// reach the processor's export and fail, rather than package the empty source folder.
Method TestExportUsesProcessor()
{
    set moduleDir = ..GetModuleDir("artifactory-export")
    set exportDir = ##class(%IPM.Utils.File).CreateTempDirectory(##class(%SYS.System).TempDirectory())
    try {
        set sc = ##class(%IPM.Main).Shell("load "_moduleDir_" -dev")
        do $$$AssertStatusOK(sc, "Loaded artifactory-export with no Artifactory server set")

        set sc = ##class(%IPM.Main).Shell("artifactory-export package -only -DPath="_exportDir)
        do $$$AssertStatusNotOK(sc, "Packaging fails when there is no artifact to bundle")
        do $$$AssertTrue($system.Status.GetErrorText(sc) [ "No artifact to export for resource /data/", "Error from the processor: "_$system.Status.GetErrorText(sc))
    } catch e {
        do $$$AssertStatusOK(e.AsStatus(), "An exception occurred in TestExportUsesProcessor.")
    }
    do ##class(%IPM.Main).Shell("uninstall artifactory-export")
    do ##class(%File).RemoveDirectoryTree(exportDir)
    do ##class(%File).RemoveDirectoryTree($system.Util.ManagerDirectory()_"artifactory-export-test")
}

}
