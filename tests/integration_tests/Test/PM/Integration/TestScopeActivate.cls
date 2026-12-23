/// A test-scoped resource does its Activate work in <code>test</code>, after Activate has run a nested Configure.
/// The module ships its ArtifactoryTarball folder already staged, so no Artifactory server is needed.
Class Test.PM.Integration.TestScopeActivate Extends Test.PM.Integration.Base
{

Method TestActivatePlacesTestScopedResource()
{
    set installDir = ##class(%File).NormalizeDirectory($system.Util.ManagerDirectory()_"test-scope-activate")
    do ##class(%File).RemoveDirectoryTree(installDir)
    try {
        set sc = ##class(%IPM.Main).Shell("load "_..GetModuleDir("test-scope-activate")_" -dev")
        do $$$AssertStatusOK(sc, "Loaded test-scope-activate")
        do $$$AssertNotTrue(##class(%File).Exists(installDir_"folder/data.txt"), "load -dev leaves the test-scoped resource out")

        set sc = ##class(%IPM.Main).Shell("test-scope-activate test")
        do $$$AssertStatusOK(sc, "Ran test")
        do $$$AssertTrue(##class(%File).Exists(installDir_"folder/data.txt"), "Activate placed the test-scoped resource")
    } catch e {
        do $$$AssertStatusOK(e.AsStatus(), "An exception occurred in TestActivatePlacesTestScopedResource.")
    }
    do ##class(%IPM.Main).Shell("uninstall test-scope-activate")
    do ##class(%File).RemoveDirectoryTree(installDir)
}

}
