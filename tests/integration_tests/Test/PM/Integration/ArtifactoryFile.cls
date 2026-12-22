Class Test.PM.Integration.ArtifactoryFile Extends Test.PM.Integration.Base
{

/// The module ships its file already staged, as an exported package does, so no Artifactory server is needed.
Method TestStagedFile()
{
    set moduleDir = ..GetModuleDir("artifactory-file")
    set installDir = ##class(%File).NormalizeDirectory($system.Util.ManagerDirectory()_"artifactory-file-test")
    set installFile = installDir_"nested/sample.txt"
    set exportDir = ##class(%IPM.Utils.File).CreateTempDirectory(##class(%SYS.System).TempDirectory())
    do ##class(%File).RemoveDirectoryTree(installDir)
    try {
        set sc = ##class(%IPM.Main).Shell("load "_moduleDir_" -dev")
        do $$$AssertStatusOK(sc, "Loaded artifactory-file")
        do $$$AssertTrue(##class(%File).Exists(installFile), "Staged file copied to "_installFile)

        set sc = ##class(%IPM.Main).Shell("artifactory-file package -only -DPath="_exportDir)
        do $$$AssertStatusOK(sc, "Packaged artifactory-file")
        set tgzFile = $zstrip(exportDir, ">", "/\")_".tgz"
        do ##class(%File).RemoveDirectoryTree(exportDir)
        do $$$AssertStatusOK(##class(%IPM.General.Archive).Extract(tgzFile, exportDir), "Extracted "_tgzFile)
        do $$$AssertTrue(##class(%File).Exists(exportDir_".testdata/sample/sample.txt"), "Package bundles the staged file")

        set sc = ##class(%IPM.Main).Shell("uninstall artifactory-file")
        do $$$AssertStatusOK(sc, "Uninstalled artifactory-file")
        do ##class(%File).RemoveDirectoryTree(installDir)

        set sc = ##class(%IPM.Main).Shell("load "_tgzFile)
        do $$$AssertStatusOK(sc, "Loaded the artifactory-file package")
        do $$$AssertTrue(##class(%File).Exists(installFile), "Bundled file copied to "_installFile)
    } catch e {
        do $$$AssertStatusOK(e.AsStatus(), "An exception occurred in TestStagedFile.")
    }
    do ##class(%IPM.Main).Shell("uninstall artifactory-file")
    do ##class(%File).RemoveDirectoryTree(installDir)
}

}
