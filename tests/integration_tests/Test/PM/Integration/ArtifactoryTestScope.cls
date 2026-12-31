/// Test-scoped ArtifactoryFile and ArtifactoryTarball resources, each shipped already staged so no Artifactory server is needed.
Class Test.PM.Integration.ArtifactoryTestScope Extends Test.PM.Integration.Base
{

Property InstallDir As %String(MAXLEN = "");

Method OnBeforeOneTest(testname As %String) As %Status
{
    set ..InstallDir = ##class(%File).NormalizeDirectory($system.Util.ManagerDirectory()_"artifactory-test-scope")
    do ##class(%File).RemoveDirectoryTree(..InstallDir)
    set sc = ##class(%IPM.Main).Shell("load "_..GetModuleDir("artifactory-test-scope")_" -dev")
    do $$$AssertStatusOK(sc, "Loaded artifactory-test-scope")
    return $$$OK
}

Method OnAfterOneTest(testname As %String) As %Status
{
    do ##class(%IPM.Main).Shell("uninstall artifactory-test-scope")
    do ##class(%File).RemoveDirectoryTree(..InstallDir)
    return $$$OK
}

Method TestTestOnlyAfterLoad()
{
    do $$$AssertNotTrue(##class(%File).Exists(..InstallDir_"sample.txt"), "load -dev does not place the file")
    do $$$AssertNotTrue(##class(%File).Exists(..InstallDir_"folder/data.txt"), "load -dev does not place the folder")
    set sc = ##class(%IPM.Main).Shell("artifactory-test-scope test -only")
    do $$$AssertStatusOK(sc, "Ran test -only")
    do ..AssertPlaced("test -only")
}

Method TestFullTestPhase()
{
    set sc = ##class(%IPM.Main).Shell("artifactory-test-scope test")
    do $$$AssertStatusOK(sc, "Ran test")
    do ..AssertPlaced("test")
}

Method TestPackageLeavesOutTestScope()
{
    set root = $zstrip(..PackageContents(""), ">", "/\")
    do $$$AssertNotTrue(##class(%File).DirectoryExists(root_"/.testdata"), "package leaves out test-scoped resources")
    set root = $zstrip(..PackageContents("-include-tests"), ">", "/\")
    do $$$AssertTrue(##class(%File).Exists(root_"/.testdata/sample/sample.txt"), "package -include-tests bundles the file")
    do $$$AssertTrue(##class(%File).Exists(root_"/.testdata/folder/data.txt"), "package -include-tests bundles the folder")
}

Method AssertPlaced(command As %String)
{
    do $$$AssertTrue(##class(%File).Exists(..InstallDir_"sample.txt"), command_" placed the file")
    do $$$AssertTrue(##class(%File).Exists(..InstallDir_"folder/data.txt"), command_" placed the folder")
}

/// Packages the module with <var>flags</var> and returns the directory its archive is extracted to.
Method PackageContents(flags As %String) As %String
{
    set exportDir = ##class(%IPM.Utils.File).CreateTempDirectory(##class(%SYS.System).TempDirectory())
    set sc = ##class(%IPM.Main).Shell("artifactory-test-scope package -only "_flags_" -DPath="_exportDir)
    do $$$AssertStatusOK(sc, "Packaged artifactory-test-scope "_flags)
    do ##class(%File).RemoveDirectoryTree(exportDir)
    do $$$AssertStatusOK(##class(%IPM.General.Archive).Extract($zstrip(exportDir, ">", "/\")_".tgz", exportDir))
    return exportDir
}

}
