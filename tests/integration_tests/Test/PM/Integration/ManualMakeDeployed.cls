Include %IPM.Common

Class Test.PM.Integration.ManualMakeDeployed Extends Test.PM.Integration.Base
{

Method OnBeforeAllTests() As %Status
{
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("repo -delete-all"), "Cleared repos")
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("repo -name oras -o -url http://oras:5000 -publish 1"), "Configured ORAS registry")
    return $$$OK
}

Method OnAfterAllTests() As %Status
{
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("repo -delete-all"), "Cleared repos")
    return $$$OK
}

Method OnBeforeOneTest(testName As %String) As %Status
{
    do ##class(%IPM.Main).Shell("uninstall manual-deploy-parent")
    do ##class(%IPM.Main).Shell("uninstall manual-deploy-app")
    do ##class(%IPM.Main).Shell("unpublish oras/manual-deploy-app all -force")
    do ##class(%IPM.Main).Shell("unpublish oras/manual-deploy-parent all -force")
    do ..DeleteManagerSubdirectory(..OutputDir())
    return $$$OK
}

Method OnAfterOneTest(testName As %String) As %Status
{
    do ##class(%IPM.Main).Shell("uninstall manual-deploy-parent")
    do ##class(%IPM.Main).Shell("uninstall manual-deploy-app")
    do ##class(%IPM.Main).Shell("unpublish oras/manual-deploy-app all -force")
    do ##class(%IPM.Main).Shell("unpublish oras/manual-deploy-parent all -force")
    do ..DeleteManagerSubdirectory(..OutputDir())
    return $$$OK
}

ClassMethod OutputDir() As %String
{
    return ##class(%File).NormalizeDirectory("manual-makedeployed", ##class(%File).ManagerDirectory())
}

Method LoadBuild(fixture As %String)
{
    do ..AssertShellOK("load " _ ..GetModuleDir("manual-makedeployed", fixture) _ " -build")
}

Method Package(
    module As %String,
    artifact As %String,
    flags As %String = "",
    Output output) As %String
{
    set command = "package " _ module _ " -only -path " _ ..OutputDir() _ artifact _ "/ " _ flags
    do ##class(%IPM.Utils.Module).BeginCaptureOutput(.captureState)
    try {
        set sc = ##class(%IPM.Main).Shell(command)
        do ##class(%IPM.Utils.Module).EndCaptureOutput(.captureState, .lines)
        $$$ThrowOnError(sc)
    } catch ex {
        do ##class(%IPM.Utils.Module).EndCaptureOutput(.captureState, .lines)
        throw ex
    }
    set output = ""
    set key = ""
    for {
        set key = $order(lines(key))
        quit:key=""
        set output = output _ lines(key) _ $char(10)
    }
    set tgzPath = ..OutputDir() _ artifact _ ".tgz"
    if '##class(%File).Exists(tgzPath) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "No .tgz found at " _ tgzPath))
    }
    return tgzPath
}

ClassMethod ExtractArtifactFiles(
    artifact As %String,
    Output directory As %String) As %List
{
    set name = $piece(##class(%File).GetFilename(artifact), ".tgz", 1)
    set directory = ##class(%File).NormalizeDirectory(name _ "-files", ..OutputDir())
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(directory))
    $$$ThrowOnError(##class(%IPM.General.Archive).Extract(artifact, directory))
    do ##class(%IPM.Utils.File).FindFiles(directory, , .found)
    set paths = ""
    for i = 1:1:found {
        set paths = paths _ $listbuild($translate($extract($list(found(i), 2), $length(directory) + 1, *), "\", "/"))
    }
    return ..SortList(paths)
}

ClassMethod HasFile(
    files As %List,
    tail As %String) As %Boolean
{
    set suffix = "/" _ tail
    set ptr = 0
    while $listnext(files, ptr, path) {
        if $extract("/" _ path, * - $length(suffix) + 1, *) = suffix {
            return 1
        }
    }
    return 0
}

ClassMethod ManifestPlatformVersion(directory As %String) As %String
{
    set stream = ##class(%Stream.FileBinary).%New()
    set sc = stream.LinkToFile(##class(%File).NormalizeFilename("module.xml", directory))
    if $$$ISERR(sc) {
        return ""
    }
    set sc = ##class(%XML.XPATH.Document).CreateFromStream(stream, .xpathDoc)
    if $$$ISERR(sc) {
        return ""
    }
    set sc = xpathDoc.EvaluateExpression("/Export/Document/Module/SystemRequirements/@Version", "string()", .versionResults)
    if $$$ISERR(sc) || (versionResults.Count() = 0) {
        return ""
    }
    return versionResults.GetAt(1).Value
}

ClassMethod IsClassDeployed(className As %String) As %Boolean
{
    set definition = ##class(%Dictionary.ClassDefinition).%OpenId(className)
    return $isobject(definition) && definition.Deployed
}

ClassMethod DeleteManagerSubdirectory(directory As %String)
{
    set managerDirectory = ##class(%File).NormalizeDirectory(##class(%File).ManagerDirectory())
    // Only ever delete a subdirectory of the manager directory
    if (directory = "") || (directory = managerDirectory) || ($extract(directory, 1, $length(managerDirectory)) '= managerDirectory) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Refusing to delete '" _ directory _ "'"))
    }
    if ##class(%File).DirectoryExists(directory) {
        $$$ThrowOnError(##class(%IPM.Utils.File).RemoveDirectoryTree(directory))
    }
}

ClassMethod SortList(list As %List) As %List
{
    set ptr = 0
    while $listnext(list, ptr, item) {
        set sorted(item) = ""
    }
    set result = ""
    set item = ""
    for {
        set item = $order(sorted(item))
        quit:item=""
        set result = result _ $listbuild(item)
    }
    return result
}

ClassMethod QueryListedModule(
    moduleName As %String,
    Output platformVersions As %String) As %Boolean
{
    set platformVersions = ""
    set rs = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT PlatformVersions FROM %IPM_Utils.Module_GetModuleList(?,?) WHERE Name = ?",
        "oras", 0, moduleName)
    if 'rs.%Next() {
        return 0
    }
    set platformVersions = rs.%Get("PlatformVersions")
    return 1
}

ClassMethod ReadFile(path As %String) As %String
{
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(path))
    set text = ""
    while 'stream.AtEnd {
        set text = text _ stream.Read()
    }
    return text
}

Method TestPackageWithoutMakeDeployedShipsSource()
{
    do ..LoadBuild("app")
    set files = ..ExtractArtifactFiles(..Package("manual-deploy-app", "source", "", .output), .dir)
    set header = "manual-deploy-app has items that makedeployed would deploy"
    do $$$AssertTrue(output [ header, "Output contains the warning header")
    do $$$AssertTrue(output [ "ManualDeploy.Main.CLS", "Output warns about ManualDeploy.Main.CLS")
    do $$$AssertTrue(output [ "ManualDeployPkg.Item.cls", "Output warns about ManualDeployPkg.Item.cls")
    do $$$AssertTrue(output [ "ManualDeploy.Routine.MAC", "Output warns about ManualDeploy.Routine.MAC")
    do $$$AssertTrue(output [ "Run makedeployed manual-deploy-app before packaging", "Output contains the fix instruction")
    do $$$AssertNotTrue(output [ "ManualDeploy.After", "Output does not mention ManualDeploy.After")
    do $$$AssertNotTrue(..HasFile(files, "studio-project/Deployed.xml"), "No Deployed.xml")
    for path = "cls/ManualDeploy/Main.cls", "cls/ManualDeployPkg/Item.cls", "rtn/ManualDeploy/Routine.rtn" {
        do $$$AssertTrue(..HasFile(files, path), "The artifact has the source " _ path)
    }
    do $$$AssertEquals(..ManifestPlatformVersion(dir), "", "The manifest has no platform pin")
    do $$$AssertNotTrue(..IsClassDeployed("ManualDeploy.Main"), "package does not deploy ManualDeploy.Main")

    // Test that packaging with Deploy.Parameter includes it in the instruction
    set artifact2 = ..Package("manual-deploy-app", "source-param", "-DDeploy.Parameter=MANUALDEPLOY", .output2)
    do $$$AssertTrue(output2 [ "-DDeploy.Parameter=MANUALDEPLOY", "Output instruction includes the parameter flag")

    do ..AssertShellOK("publish manual-deploy-app -only")
    do $$$AssertTrue(..QueryListedModule("manual-deploy-app", .platforms), "manual-deploy-app is published")
    do $$$AssertEquals(platforms, "", "A source package has no Deployed flag or platform tag")
}

Method TestMakeDeployedThenPackageShipsDeployed()
{
    do ..LoadBuild("app")
    do ..AssertShellOK("makedeployed manual-deploy-app")
    set files = ..ExtractArtifactFiles(..Package("manual-deploy-app", "deployed", "", .output), .dir)
    do $$$AssertNotTrue(output [ "makedeployed would deploy", "No warning after makedeployed")
    do $$$AssertTrue(..HasFile(files, "studio-project/Deployed.xml"), "The artifact has Deployed.xml")
    for path = "cls/ManualDeploy/Main.cls", "rtn/ManualDeploy/Routine.rtn" {
        do $$$AssertNotTrue(..HasFile(files, path), "The artifact has no source " _ path)
    }
    do $$$AssertEquals(..ManifestPlatformVersion(dir), $$$CurrentPlatformVersion, "The manifest pins the platform")
}

Method TestLoadAfterMakeDeployedShipsSource()
{
    do ..LoadBuild("app")
    do ..AssertShellOK("makedeployed manual-deploy-app")
    do ..LoadBuild("app")
    set files = ..ExtractArtifactFiles(..Package("manual-deploy-app", "reloaded", "", .output), .dir)
    set header = "manual-deploy-app has items that makedeployed would deploy"
    do $$$AssertTrue(output [ header, "Output contains the warning header after reload")
    do $$$AssertNotTrue(..HasFile(files, "studio-project/Deployed.xml"), "No Deployed.xml after load -build")
    do $$$AssertTrue(..HasFile(files, "cls/ManualDeploy/Main.cls"), "The artifact has the source of ManualDeploy.Main")
    do $$$AssertEquals(..ManifestPlatformVersion(dir), "", "No platform pin after load -build")
}

Method TestDeployParameterKeepsSourceInDeployedXML()
{
    do ..LoadBuild("app")
    do ..AssertShellOK("makedeployed manual-deploy-app -DDeploy.Parameter=MANUALDEPLOY")
    do $$$AssertNotTrue(..IsClassDeployed("ManualDeploy.Kept"), "MANUALDEPLOY=0 keeps ManualDeploy.Kept undeployed")
    set artifact = ..Package("manual-deploy-app", "kept", "-DDeploy.Parameter=MANUALDEPLOY", .output)
    do $$$AssertNotTrue(output [ "ManualDeploy.Kept", "Output does not warn about ManualDeploy.Kept since MANUALDEPLOY=0")
    set files = ..ExtractArtifactFiles(artifact, .dir)
    set deployedXML = ##class(%File).NormalizeFilename("studio-project/Deployed.xml", dir)
    do $$$AssertTrue(..ReadFile(deployedXML) [ "return &quot;kept&quot;", "Deployed.xml carries the source of ManualDeploy.Kept")
    do $$$AssertNotTrue(..HasFile(files, "cls/ManualDeploy/Kept.cls"), "ManualDeploy.Kept is not exported beside Deployed.xml")
    do ..AssertShellOK("uninstall manual-deploy-app")
    do ..AssertShellOK("load " _ artifact)
    do $$$AssertEquals(##class(ManualDeploy.Kept).Hello(), "kept", "ManualDeploy.Kept loads from Deployed.xml")
    do $$$AssertNotTrue(..IsClassDeployed("ManualDeploy.Kept"), "ManualDeploy.Kept installs undeployed")
    do $$$AssertTrue(..IsClassDeployed("ManualDeploy.Main"), "ManualDeploy.Main installs deployed")
}

Method TestMakeDeployedTwice()
{
    do ..LoadBuild("app")
    for item = "ManualDeploy.Main.CLS", "ManualDeployPkg.Item.cls", "ManualDeploy.Routine.MAC" {
        do $$$AssertNotTrue(##class(%IPM.Utils.Module).IsDeployed(item), item _ " is not deployed after load -build")
    }
    do ..AssertShellOK("makedeployed manual-deploy-app")
    do ..AssertShellOK("makedeployed manual-deploy-app")
    for item = "ManualDeploy.Main.CLS", "ManualDeployPkg.Item.cls", "ManualDeploy.Routine.MAC" {
        do $$$AssertTrue(##class(%IPM.Utils.Module).IsDeployed(item), item _ " is deployed")
    }
    do $$$AssertNotTrue(##class(%IPM.Utils.Module).IsDeployed("ManualDeploy.After.CLS"), "ManualDeploy.After is not deployed")
    do $$$AssertEquals($$Hello^ManualDeploy.Routine(), "routine", "The deployed routine runs")
    do $$$AssertEquals(##class(ManualDeploy.Main).Hello(), "main", "The deployed class runs")
}

Method TestProdLoadOfDeployedArtifactWithCompileAfter()
{
    do ..LoadBuild("app")
    do ..AssertShellOK("makedeployed manual-deploy-app")
    set artifact = ..Package("manual-deploy-app", "compile-after")
    do ..AssertShellOK("uninstall manual-deploy-app")
    do ..AssertShellOK("load " _ artifact)
    do $$$AssertEquals(##class(ManualDeploy.After).Hello(), "after", "ManualDeploy.After compiles after the deployed ManualDeploy.Main")
}

Method TestPublishAfterMakeDeployed()
{
    do ..LoadBuild("app")
    do ..AssertShellOK("makedeployed manual-deploy-app")
    do ..AssertShellOK("publish manual-deploy-app")
    do $$$AssertTrue(..QueryListedModule("manual-deploy-app", .platforms), "manual-deploy-app is published")
    do $$$AssertEquals(platforms, $$$CurrentPlatformVersion, "The tag carries the platform")
    do $$$AssertEquals(##class(ManualDeploy.After).Hello(), "after", "ManualDeploy.After still compiles after the deployed ManualDeploy.Main")
}

Method TestBuildInstallOfDeployedArtifactRepublishes()
{
    do ..LoadBuild("app")
    do ..AssertShellOK("makedeployed manual-deploy-app")
    set artifact = ..Package("manual-deploy-app", "mirror")
    do ..AssertShellOK("uninstall manual-deploy-app")
    do ..AssertShellOK("load " _ artifact _ " -build")
    do ..AssertShellOK("publish manual-deploy-app")
    do $$$AssertTrue(..QueryListedModule("manual-deploy-app", .platforms), "manual-deploy-app is republished")
    do $$$AssertEquals(platforms, $$$CurrentPlatformVersion, "The republished tag carries the platform")
    set files = ..ExtractArtifactFiles(..Package("manual-deploy-app", "mirror-again"))
    do $$$AssertTrue(..HasFile(files, "studio-project/Deployed.xml"), "Repackaging keeps Deployed.xml")
}

Method TestExportDepsWarnsForParentOnly()
{
    do ..LoadBuild("app")
    do ..LoadBuild("parent")
    do ..AssertShellOK("makedeployed manual-deploy-app")
    set artifact = ..Package("manual-deploy-parent", "deps", "-export-deps 1", .output)
    set header = "manual-deploy-parent has items that makedeployed would deploy"
    do $$$AssertTrue(output [ header, "Output contains the warning header for parent")
    do $$$AssertNotTrue(output [ "manual-deploy-app", "Output does not warn about deployed dependency manual-deploy-app")
    do $$$AssertTrue(output [ "Run makedeployed manual-deploy-parent -r before packaging", "Output contains the fix instruction with -r flag")

    set files = ..ExtractArtifactFiles(artifact, .dir)
    set appDir = ""
    for i = 1:1:$listlength(files) {
        set file = $listget(files, i)
        if file [ ".modules/" {
            set appDir = $piece(file, "/", 1, 2)
            quit
        }
    }
    do $$$AssertNotEquals(appDir, "", "Found the dependency's directory")
    do $$$AssertTrue(..HasFile(files, appDir _ "/studio-project/Deployed.xml"), "Dependency has Deployed.xml")
    do $$$AssertTrue(..HasFile(files, "cls/ManualDeployParent/Main.cls"), "Parent source is present")
    set depModulePath = ##class(%File).NormalizeFilename("module.xml", ##class(%File).NormalizeDirectory(appDir, dir))
    do $$$AssertEquals(..ManifestPlatformVersion(##class(%File).GetDirectory(depModulePath, 1)), $$$CurrentPlatformVersion, "Dependency manifest is pinned")

    do ..AssertShellOK("publish manual-deploy-parent -only -DExportDependencies=1")
    do $$$AssertTrue(..QueryListedModule("manual-deploy-parent", .platforms), "manual-deploy-parent is published")
    do $$$AssertEquals(platforms, $$$CurrentPlatformVersion, "Platform version set for deployed parent")
}

Method TestNoWarningInDevMode()
{
    do ..AssertShellOK("load " _ ..GetModuleDir("manual-makedeployed", "app") _ " -dev")
    set artifact = ..Package("manual-deploy-app", "dev-mode", "", .output)
    do $$$AssertNotTrue(output [ "makedeployed would deploy", "No warning in dev mode")
}

}
