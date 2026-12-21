Class Test.PM.Integration.DeployedItems Extends Test.PM.Integration.Base
{

Parameter ModuleFolder = "deployable-test";

Parameter ModuleName = "deployable-test";

Method OnBeforeAllTests() As %Status
{
    // Enable interoperability to satisfy SystemRequirements
    set sc = $$$OK
    do $$$AssertStatusOK(##class(%EnsembleMgr).EnableNamespace($namespace))
    return sc
}

Method OnAfterAllTests() As %Status
{
    // Disable interoperability
    set sc = $$$OK
    do $$$AssertStatusOK(##class(%EnsembleMgr).DisableNamespace($namespace))
    return sc
}

Method TestDeployedItems()
{
    do ..SetupModule()

    set tmpDir = $$$FileTempDir _ "package"
    set sc = ##class(%IPM.Main).Shell("package " _..#ModuleName _ " -only -v -path " _ tmpDir)
    do $$$AssertStatusOK(sc, "Successfully packaged module to "_tmpDir)
    do ..SetupOrasRegistry()
    set sc = ##class(%IPM.Main).Shell("publish "_..#ModuleName_" -v -only")
    do $$$AssertStatusOK(sc, "Successfully published module")
    do ..UninstallModule()

    set sc = ##class(%IPM.Main).Shell("load -v "_tmpDir_".tgz")
    do $$$AssertStatusOK(sc, "Successfully loaded module with deployed items at "_tmpDir)
    set baseClass = ##class(%Dictionary.ClassDefinition).%OpenId("DeployableTest.Main")
    do $$$AssertTrue($isobject(baseClass) && baseClass.Deployed, "Base class deployed.")
    do ..RunDeployedCode()
    do ..UninstallModule()

    set sc = ##class(%IPM.Main).Shell("install "_..#ModuleName)
    do $$$AssertStatusOK(sc, "Successfully installed module")

    do ..RunDeployedCode()
    do ..UninstallModule()
    do ..DeleteRepos()
}

/// Loads the module in build mode and runs makedeployed to prepare it for packaging.
Method SetupModule(recurse As %Boolean = 0)
{
    set folder = ..GetModuleDir(..#ModuleFolder)
    set sc = ##class(%IPM.Main).Shell("load -v -build "_folder)
    do $$$AssertStatusOK(sc, "Successfully loaded module at "_folder)
    set recurseFlag = $select(recurse: " -r", 1: "")
    set sc = ##class(%IPM.Main).Shell("makedeployed "_..#ModuleName_recurseFlag)
    do $$$AssertStatusOK(sc, "Successfully ran makedeployed for "_..#ModuleName)
}

Method UninstallModule()
{
    set sc = ##class(%IPM.Main).Shell("uninstall "_..#ModuleName)
    do $$$AssertStatusOK(sc, "Successfully uninstalled module")
    try {
        do ##class(DeployableTest.Main).Hello()
        do $$$AssertFailure("Should not be able to run method after uninstall")
    } catch ex {
        do $$$AssertSuccess("Run method after uninstall failed as expected")
    }
}

Method RunDeployedCode()
{
    try {
        do ##class(DeployableTest.Main).Hello()
        do $$$AssertSuccess("Successfully ran method from deployed item")
    } catch ex {
        do $$$AssertFailure("Failed to run method from deployed item: "_ex.AsStatus())
    }
}

Method SetupOrasRegistry()
{
    set sc = ##class(%IPM.Main).Shell("repo -delete-all")
    do $$$AssertStatusOK(sc, "Successfully deleted modules")

    set sc = ##class(%IPM.Main).Shell("repo -name oras -o -url http://oras:5000 -publish 1")
    do $$$AssertStatusOK(sc, "Successfully setup oras registry")
}

Method DeleteRepos()
{
    set sc = ##class(%IPM.Main).Shell("repo -delete-all")
    do $$$AssertStatusOK(sc, "Successfully deleted repos")
}

Method TestDeployedDependencies()
{
    do ..SetupModule(1)

    set tmpDir = $$$FileTempDir _ "package"
    set sc = ##class(%IPM.Main).Shell("package " _..#ModuleName _ " -v -export-deps 1 -path " _ tmpDir)
    do $$$AssertStatusOK(sc, "Successfully packaged module to "_tmpDir)

    // Uninstall modules and delete repos, then load from tarball
    set sc = ##class(%IPM.Main).Shell("uninstall -all")
    do $$$AssertStatusOK(sc, "Successfully uninstalled modules")
    set sc = ##class(%IPM.Main).Shell("repo -delete-all")
    do $$$AssertStatusOK(sc, "Successfully deleted repos")
    set sc = ##class(%IPM.Main).Shell("load -v "_tmpDir_".tgz")
    do $$$AssertStatusOK(sc, "Successfully loaded module with deployed items at "_tmpDir)

    // Check the class properties to confirm loaded as deployed
    set baseClass = ##class(%Dictionary.ClassDefinition).%OpenId("DeployableTest.Main")
    do $$$AssertTrue(baseClass.Deployed, "Base class deployed.")
    set depClass = ##class(%Dictionary.ClassDefinition).%OpenId("DeployableDepTest.Main")
    do $$$AssertTrue(depClass.Deployed, "Dep class deployed.")

    // Uninstall module and reset registry
    do ..UninstallModule()
    do ..DeleteRepos()
}

}
