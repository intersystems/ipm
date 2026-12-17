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
    do ..Cleanup()
    return $$$OK
}

Method OnAfterOneTest(testName As %String) As %Status
{
    do ..Cleanup()
    return $$$OK
}

Method Cleanup()
{
    do ##class(%IPM.Main).Shell("uninstall manual-deploy-parent")
    do ##class(%IPM.Main).Shell("uninstall deployed-mappings")
    do ##class(%IPM.Main).Shell("unpublish oras/deployed-mappings all -force")
    do ##class(%IPM.Main).Shell("unpublish oras/manual-deploy-parent all -force")
    do ..DeleteManagerSubdirectory(..OutputDir())
}

/// deployed-mappings has a Deploy="true" class, package and routine, plus the DeployMapK classes this test needs.
ClassMethod AppDir() As %String
{
    return ..GetModuleDir("deployed-mappings")
}

ClassMethod OutputDir() As %String
{
    return ##class(%File).NormalizeDirectory("manual-makedeployed", ##class(%File).ManagerDirectory())
}

Method LoadBuild(directory As %String)
{
    do ..AssertShellOK("load " _ directory _ " -build")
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
    merge output = lines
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
    return paths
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

/// Returns the SystemRequirements Version in the module.xml in directory, or "" if there is none.
ClassMethod GetManifestPlatformVersion(directory As %String) As %String
{
    set stream = ##class(%Stream.FileBinary).%New()
    $$$ThrowOnError(stream.LinkToFile(##class(%File).NormalizeFilename("module.xml", directory)))
    if stream.Size = 0 {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "No module.xml in " _ directory))
    }
    $$$ThrowOnError(##class(%XML.XPATH.Document).CreateFromStream(stream, .xpathDoc))
    $$$ThrowOnError(xpathDoc.EvaluateExpression("/Export/Document/Module/SystemRequirements/@Version", "string()", .versionResults))
    if versionResults.Count() = 0 {
        return ""
    }
    return versionResults.GetAt(1).Value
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
    do ..LoadBuild(..AppDir())
    set files = ..ExtractArtifactFiles(..Package("deployed-mappings", "source", "", .output), .dir)
    set header = "deployed-mappings has items that makedeployed would deploy"
    do $$$AssertTrue(..OutputContains(.output, header), "Output contains the warning header")
    do $$$AssertTrue(..OutputContains(.output, "DeployMapA.First.CLS"), "Output warns about DeployMapA.First.CLS")
    do $$$AssertTrue(..OutputContains(.output, "DeployMapP.Inner.Thing.cls"), "Output warns about DeployMapP.Inner.Thing.cls")
    do $$$AssertTrue(..OutputContains(.output, "DeployMapR.Routine.MAC"), "Output warns about DeployMapR.Routine.MAC")
    do $$$AssertTrue(..OutputContains(.output, "Run makedeployed deployed-mappings before packaging"), "Output contains the fix instruction")
    do $$$AssertNotTrue(..OutputContains(.output, "DeployMapK.After"), "Output does not mention DeployMapK.After")
    do $$$AssertNotTrue(..HasFile(files, "studio-project/Deployed.xml"), "No Deployed.xml")
    for path = "cls/DeployMapA/First.cls", "cls/DeployMapP/Inner/Thing.cls", "rtn/DeployMapR/Routine.rtn" {
        do $$$AssertTrue(..HasFile(files, path), "The artifact has the source " _ path)
    }
    do $$$AssertEquals(..GetManifestPlatformVersion(dir), "", "The manifest has no platform pin")
    do $$$AssertNotTrue(##class(%IPM.Utils.Module).IsDeployed("DeployMapA.First.CLS"), "package does not deploy DeployMapA.First")

    // Test that packaging with Deploy.Parameter includes it in the instruction
    do ..Package("deployed-mappings", "source-param", "-DDeploy.Parameter=MANUALDEPLOY", .output2)
    do $$$AssertTrue(..OutputContains(.output2, "-DDeploy.Parameter=MANUALDEPLOY"), "Output instruction includes the parameter flag")

    do ..AssertShellOK("publish deployed-mappings -only")
    do $$$AssertTrue(..QueryListedModule("deployed-mappings", .platforms), "deployed-mappings is published")
    do $$$AssertEquals(platforms, "", "A source package has no Deployed flag or platform tag")
}

Method TestMakeDeployedThenPackageShipsDeployed()
{
    do ..LoadBuild(..AppDir())
    do ..AssertShellOK("makedeployed deployed-mappings")
    set artifact = ..Package("deployed-mappings", "deployed", "", .output)
    set files = ..ExtractArtifactFiles(artifact, .dir)
    do $$$AssertNotTrue(..OutputContains(.output, "makedeployed would deploy"), "No warning after makedeployed")
    do $$$AssertTrue(..HasFile(files, "studio-project/Deployed.xml"), "The artifact has Deployed.xml")
    for path = "cls/DeployMapA/First.cls", "rtn/DeployMapR/Routine.rtn" {
        do $$$AssertNotTrue(..HasFile(files, path), "The artifact has no source " _ path)
    }
    do $$$AssertEquals(..GetManifestPlatformVersion(dir), $$$CurrentPlatformVersion, "The manifest pins the platform")

    // Continues: a prod load of the artifact compiles DeployMapK.After after the deployed DeployMapA.First
    do ..AssertShellOK("uninstall deployed-mappings")
    do ..AssertShellOK("load " _ artifact)
    do $$$AssertEquals(##class(DeployMapK.After).Hello(), "after", "DeployMapK.After compiles after the deployed DeployMapA.First")
}

Method TestLoadAfterMakeDeployedShipsSource()
{
    do ..LoadBuild(..AppDir())
    do ..AssertShellOK("makedeployed deployed-mappings")
    do ..LoadBuild(..AppDir())
    set files = ..ExtractArtifactFiles(..Package("deployed-mappings", "reloaded", "", .output), .dir)
    set header = "deployed-mappings has items that makedeployed would deploy"
    do $$$AssertTrue(..OutputContains(.output, header), "Output contains the warning header after reload")
    do $$$AssertNotTrue(..HasFile(files, "studio-project/Deployed.xml"), "No Deployed.xml after load -build")
    do $$$AssertTrue(..HasFile(files, "cls/DeployMapA/First.cls"), "The artifact has the source of DeployMapA.First")
    do $$$AssertEquals(..GetManifestPlatformVersion(dir), "", "No platform pin after load -build")
}

Method TestDeployParameterKeepsSourceInDeployedXML()
{
    do ..LoadBuild(..AppDir())
    do ..AssertShellOK("makedeployed deployed-mappings -DDeploy.Parameter=MANUALDEPLOY")
    do $$$AssertNotTrue(##class(%IPM.Utils.Module).IsDeployed("DeployMapK.Kept.CLS"), "MANUALDEPLOY=0 keeps DeployMapK.Kept undeployed")
    set artifact = ..Package("deployed-mappings", "kept", "-DDeploy.Parameter=MANUALDEPLOY", .output)
    do $$$AssertNotTrue(..OutputContains(.output, "DeployMapK.Kept"), "Output does not warn about DeployMapK.Kept since MANUALDEPLOY=0")
    set files = ..ExtractArtifactFiles(artifact, .dir)
    set deployedXML = ##class(%File).NormalizeFilename("studio-project/Deployed.xml", dir)
    do $$$AssertTrue(..ReadFile(deployedXML) [ "return &quot;kept&quot;", "Deployed.xml carries the source of DeployMapK.Kept")
    do $$$AssertNotTrue(..HasFile(files, "cls/DeployMapK/Kept.cls"), "DeployMapK.Kept is not exported beside Deployed.xml")
    do ..AssertShellOK("uninstall deployed-mappings")
    do ..AssertShellOK("load " _ artifact)
    do $$$AssertEquals(##class(DeployMapK.Kept).Hello(), "kept", "DeployMapK.Kept loads from Deployed.xml")
    do $$$AssertNotTrue(##class(%IPM.Utils.Module).IsDeployed("DeployMapK.Kept.CLS"), "DeployMapK.Kept installs undeployed")
    do $$$AssertTrue(##class(%IPM.Utils.Module).IsDeployed("DeployMapA.First.CLS"), "DeployMapA.First installs deployed")
}

Method TestMakeDeployedTwice()
{
    do ..LoadBuild(..AppDir())
    for item = "DeployMapA.First.CLS", "DeployMapP.Inner.Thing.cls", "DeployMapR.Routine.MAC" {
        do $$$AssertNotTrue(##class(%IPM.Utils.Module).IsDeployed(item), item _ " is not deployed after load -build")
    }
    do ..AssertShellOK("makedeployed deployed-mappings")
    do ..AssertShellOK("makedeployed deployed-mappings")
    for item = "DeployMapA.First.CLS", "DeployMapP.Inner.Thing.cls", "DeployMapR.Routine.MAC" {
        do $$$AssertTrue(##class(%IPM.Utils.Module).IsDeployed(item), item _ " is deployed")
    }
    do $$$AssertNotTrue(##class(%IPM.Utils.Module).IsDeployed("DeployMapK.After.CLS"), "DeployMapK.After is not deployed")
    do $$$AssertEquals($$Hello^DeployMapR.Routine(), "routine", "The deployed routine runs")
    do $$$AssertEquals(##class(DeployMapA.First).Hello(), "first", "The deployed class runs")
}

Method TestPublishAfterMakeDeployed()
{
    do ..LoadBuild(..AppDir())
    do ..AssertShellOK("makedeployed deployed-mappings")
    do ..AssertShellOK("publish deployed-mappings")
    do $$$AssertTrue(..QueryListedModule("deployed-mappings", .platforms), "deployed-mappings is published")
    do $$$AssertEquals(platforms, $$$CurrentPlatformVersion, "The tag carries the platform")
    do $$$AssertEquals(##class(DeployMapK.After).Hello(), "after", "DeployMapK.After still compiles after the deployed DeployMapA.First")
}

Method TestBuildInstallOfDeployedArtifactRepublishes()
{
    do ..LoadBuild(..AppDir())
    do ..AssertShellOK("makedeployed deployed-mappings")
    set artifact = ..Package("deployed-mappings", "mirror")
    do ..AssertShellOK("uninstall deployed-mappings")
    do ..AssertShellOK("load " _ artifact _ " -build")
    do ..AssertShellOK("publish deployed-mappings")
    do $$$AssertTrue(..QueryListedModule("deployed-mappings", .platforms), "deployed-mappings is republished")
    do $$$AssertEquals(platforms, $$$CurrentPlatformVersion, "The republished tag carries the platform")
    set files = ..ExtractArtifactFiles(..Package("deployed-mappings", "mirror-again"))
    do $$$AssertTrue(..HasFile(files, "studio-project/Deployed.xml"), "Repackaging keeps Deployed.xml")
}

Method TestExportDepsWarnsForParentOnly()
{
    do ..LoadBuild(..AppDir())
    do ..LoadBuild(..GetModuleDir("manual-makedeployed", "parent"))
    do ..AssertShellOK("makedeployed deployed-mappings")
    set artifact = ..Package("manual-deploy-parent", "deps", "-export-deps 1", .output)
    set header = "manual-deploy-parent has items that makedeployed would deploy"
    do $$$AssertTrue(..OutputContains(.output, header), "Output contains the warning header for parent")
    do $$$AssertNotTrue(..OutputContains(.output, "deployed-mappings"), "Output does not warn about deployed dependency deployed-mappings")
    do $$$AssertTrue(..OutputContains(.output, "Run makedeployed manual-deploy-parent before packaging"), "Output gives the fix instruction for the root without -r")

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
    do $$$AssertEquals(..GetManifestPlatformVersion(##class(%File).NormalizeDirectory(appDir, dir)), $$$CurrentPlatformVersion, "Dependency manifest is pinned")

    do ..AssertShellOK("publish manual-deploy-parent -only -DExportDependencies=1")
    do $$$AssertTrue(..QueryListedModule("manual-deploy-parent", .platforms), "manual-deploy-parent is published")
    do $$$AssertEquals(platforms, $$$CurrentPlatformVersion, "Platform version set for deployed parent")
}

Method TestNoWarningInDevMode()
{
    do ..AssertShellOK("load " _ ..AppDir() _ " -dev")
    set artifact = ..Package("deployed-mappings", "dev-mode", "", .output)
    do $$$AssertNotTrue(..OutputContains(.output, "makedeployed would deploy"), "No warning in dev mode")
}

}
