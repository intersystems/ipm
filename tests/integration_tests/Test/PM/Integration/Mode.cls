Include %IPM.Common

/// Tests for install modes (dev, build, prod). Each scenario starts from Reset()
/// unless its comment says it continues from the previous one.
/// Fixtures are in _data/mode-test/.
/// Tests use a copy of it for performance, which is also the root of the filesystem repo mode-test-fs.
Class Test.PM.Integration.Mode Extends Test.PM.Integration.Base
{

Parameter FsRepo = "mode-test-fs";

/// Python package installed by mode-test-items' PythonWheel.
Parameter WheelPackage = "tomli";

Parameter WheelVersion = "2.5.0";

/// Database that TestMappingsByMode maps ModeTest and ^ModeTest.* to, so resources in them need their own mappings.
Parameter ScratchDB = "MODETESTMAP";

/// Namespace TestDatabasePackageUnloadsTestResources packages from.
Parameter PackagingNS = "MODETESTDBPKG";

Method OnBeforeAllTests() As %Status
{
    do ..CopyFixtures()
    do ..Reset()
    return $$$OK
}

Method OnAfterOneTest(testName As %String) As %Status
{
    do ..Reset()
    // After Reset, which deletes the ModeTest mappings that point into it
    if ..NamespaceExists(..#ScratchDB) {
        do $$$AssertStatusOK(##class(%IPM.Test.Utils).DeleteNamespace(..#ScratchDB), "Deleted " _ ..#ScratchDB)
    }
    do ..DeletePackagingNamespace()
    return $$$OK
}

Method OnAfterAllTests() As %Status
{
    do ..Reset()
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("repo -delete -name " _ ..#FsRepo), "Deleted " _ ..#FsRepo)
    do ..DeleteManagerSubdirectory(..GetFixtureRoot())
    return $$$OK
}

// ===== Test infrastructure =====

/// Uninstalls every module except IPM, removes mappings, web applications, output, and markers, and makes the mode-test-fs repo writable.
/// With keepOutput, ${mgrdir}mode-test/ and the artifacts in it stay.
Method Reset(keepOutput As %Boolean = 0)
{
    do ##class(%IPM.Main).Shell("uninstall -all -force -global")
    // Uninstall leaves these behind
    do ..KillSourcesEntries()
    do ..DeleteStudioProjects()
    do ..DeleteUnitTestClasses()
    do ..DeleteMappings()
    do ..EnsureFsRepo()
    do ..DeleteWebApplications()
    do ..RemoveWheelPackage()
    if 'keepOutput {
        do ..DeleteManagerSubdirectory(..GetOutputDirectory())
    }
    kill ^IRIS.Temp.ModeTest
    do ..KillModeTestGlobals()
}

/// Creates mode-test-fs unless it exists and is writable, for performance.
Method EnsureFsRepo()
{
    set repo = ##class(%IPM.Repo.Definition).ServerDefinitionKeyOpen(..#FsRepo)
    if $isobject(repo) && 'repo.ReadOnly {
        return
    }
    do ..CreateFsRepo()
}

/// Creates mode-test-fs on the fixture copy, replacing any existing definition.
Method CreateFsRepo(readOnly As %Boolean = 0)
{
    if ##class(%IPM.Repo.Definition).ServerDefinitionKeyExists(..#FsRepo) {
        do $$$AssertStatusOK(##class(%IPM.Main).Shell("repo -delete -name " _ ..#FsRepo), "Deleted " _ ..#FsRepo)
    }
    set command = "repo -n " _ ..#FsRepo _ " -fs -path " _ ..GetFixtureRoot() _ " -snapshots 1"
    if readOnly {
        set command = command _ " -read-only 1"
    }
    do $$$AssertStatusOK(##class(%IPM.Main).Shell(command), command)
}

/// Deletes package and global mappings for ModeTest* in the current namespace.
ClassMethod DeleteMappings()
{
    new $namespace
    set namespace = $namespace
    set $namespace = "%SYS"
    for mapClass = "Config.MapPackages", "Config.MapGlobals" {
        set statement = ##class(%SQL.Statement).%New()
        $$$ThrowOnError(statement.%PrepareClassQuery(mapClass, "List"))
        set result = statement.%Execute(namespace, "ModeTest*")
        $$$ThrowSQLIfError(result.%SQLCODE, result.%Message)
        set names = ""
        while result.%Next(.sc) {
            $$$ThrowOnError(sc)
            set names = names _ $listbuild(result.%Get("Name"))
        }
        $$$ThrowOnError(sc)
        set ptr = 0
        while $listnext(names, ptr, name) {
            $$$ThrowOnError($classmethod(mapClass, "Delete", namespace, name))
        }
    }
}

ClassMethod DeleteWebApplications()
{
    new $namespace
    set $namespace = "%SYS"
    for name = "/mode-test-prod", "/mode-test-scoped" {
        if ##class(Security.Applications).Exists(name) {
            $$$ThrowOnError(##class(Security.Applications).Delete(name))
        }
    }
}

/// Removes the package that mode-test-items' PythonWheel installs, which uninstalling the module leaves behind.
/// pip has no uninstall for a --target directory, so this deletes what the wheel installed there.
ClassMethod RemoveWheelPackage()
{
    set target = ..GetPythonTargetDirectory()
    for name = ..#WheelPackage, ..#WheelPackage _ "-" _ ..#WheelVersion _ ".dist-info" {
        set directory = ##class(%File).NormalizeDirectory(name, target)
        // Only ever delete a subdirectory of the pip target directory
        if (name = "") || (directory = target) || ($extract(directory, 1, $length(target)) '= target) {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Refusing to delete '" _ directory _ "'"))
        }
        if ##class(%File).DirectoryExists(directory) {
            $$$ThrowOnError(##class(%IPM.Utils.File).RemoveDirectoryTree(directory))
        }
    }
}

/// Returns the directory PythonWheel resources install into.
ClassMethod GetPythonTargetDirectory() As %String
{
    return ##class(%File).NormalizeDirectory("python", ##class(%File).ManagerDirectory())
}

/// Returns ${mgrdir}mode-test/, where tests write artifacts and copies.
ClassMethod GetOutputDirectory() As %String
{
    return ##class(%File).NormalizeDirectory("mode-test", ##class(%File).ManagerDirectory())
}

/// Returns ${mgrdir}mode-test-fixtures/, a copy of _data/mode-test/ outside the bind mount, for performance.
/// It is copied once for all tests, so tests must not edit it.
ClassMethod GetFixtureRoot() As %String
{
    return ##class(%File).NormalizeDirectory("mode-test-fixtures", ##class(%File).ManagerDirectory())
}

ClassMethod CopyFixtures()
{
    do ..DeleteManagerSubdirectory(..GetFixtureRoot())
    if '##class(%File).CopyDir(..GetModuleDir("mode-test"), ..GetFixtureRoot(), 1) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Could not copy the mode-test fixtures to " _ ..GetFixtureRoot()))
    }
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

/// Kills ^ModeTest and every global whose name starts with it.
ClassMethod KillModeTestGlobals()
{
    kill ^ModeTest
    set name = "^ModeTest"
    for {
        set name = $order(^$global(name))
        if (name = "") || ($extract(name, 1, $length("^ModeTest")) '= "^ModeTest") {
            quit
        }
        kill @name
    }
}

/// Returns the ^Sources entries of mode-test modules and their resources as a list of $listbuild(type, name).
/// With resourcesOnly, leaves out the module entries.
ClassMethod GetSourcesEntries(resourcesOnly As %Boolean = 0) As %List
{
    set entries = ""
    set type = ""
    for {
        set type = $order(^Sources(type))
        if type = "" {
            quit
        }
        if (type = "MODULE") && resourcesOnly {
            continue
        }
        set prefix = $select(type = "MODULE": "mode-test", 1: "ModeTest")
        set name = prefix
        if '$data(^Sources(type, name)) {
            set name = $order(^Sources(type, name))
        }
        while (name '= "") && ($extract(name, 1, $length(prefix)) = prefix) {
            set entries = entries _ $listbuild($listbuild(type, name))
            set name = $order(^Sources(type, name))
        }
    }
    return entries
}

ClassMethod KillSourcesEntries(resourcesOnly As %Boolean = 0)
{
    set entries = ..GetSourcesEntries(resourcesOnly)
    set ptr = 0
    while $listnext(entries, ptr, entry) {
        kill ^Sources($list(entry, 1), $list(entry, 2))
    }
}

ClassMethod DeleteStudioProjects()
{
    set result = ##class(%SQL.Statement).%ExecDirect(, "select Name from %Studio.Project where Name %STARTSWITH 'mode-test'")
    $$$ThrowSQLIfError(result.%SQLCODE, result.%Message)
    set names = ""
    while result.%Next(.sc) {
        $$$ThrowOnError(sc)
        set names = names _ $listbuild(result.%Get("Name"))
    }
    $$$ThrowOnError(sc)
    set ptr = 0
    while $listnext(names, ptr, name) {
        $$$ThrowOnError(##class(%Studio.Project).%DeleteId(name))
    }
}

ClassMethod DeleteUnitTestClasses()
{
    for package = "ModeTestItems.Tests", "ModeTestDep.Tests" {
        if $extract($order(^oddDEF(package _ ".")), 1, $length(package) + 1) = (package _ ".") {
            $$$ThrowOnError($system.OBJ.DeletePackage(package, "-d"))
        }
    }
}

/// Returns whether Studio project projectName has item itemName, such as ModeTest.Dev.CLS.
ClassMethod ProjectHasItem(
	projectName As %String,
	itemName As %String) As %Boolean
{
    set project = ##class(%Studio.Project).%OpenId(projectName, , .sc)
    $$$ThrowOnError(sc)
    set target = $zconvert(itemName, "U")
    set key = ""
    for {
        set item = project.Items.GetNext(.key)
        if key = "" {
            quit
        }
        if ($zconvert(item.Name _ "." _ item.Type, "U") = target) || ($zconvert(item.Name, "U") = target) {
            return 1
        }
    }
    return 0
}

/// Returns the value of field label in the output of `show moduleName`, or "" when the field is not shown.
Method GetShowField(
	moduleName As %String,
	label As %String) As %String
{
    do ##class(%IPM.Utils.Module).BeginCaptureOutput(.cookie)
    set sc = ##class(%IPM.Main).Shell("show " _ moduleName)
    do ##class(%IPM.Utils.Module).EndCaptureOutput(cookie, .output)
    do $$$AssertStatusOK(sc, "show " _ moduleName)
    set prefix = label _ ":"
    set key = ""
    for {
        set key = $order(output(key), 1, line)
        if key = "" {
            quit
        }
        set line = $zstrip(line, "<W")
        if $extract(line, 1, $length(prefix)) = prefix {
            return $zstrip($extract(line, $length(prefix) + 1, *), "<>W")
        }
    }
    return ""
}

/// Asserts that the markers set in namespace are exactly expected. With prefix, only markers starting with it are compared.
Method AssertMarkers(
	expected As %List,
	namespace As %String = {$namespace},
	prefix As %String = "")
{
    set actual = ""
    set tag = ""
    for {
        set tag = $order(^IRIS.Temp.ModeTest(namespace, tag))
        if tag = "" {
            quit
        }
        if $extract(tag, 1, $length(prefix)) = prefix {
            set actual = actual _ $listbuild(tag)
        }
    }
    set ptr = 0
    while $listnext(expected, ptr, tag) {
        set sorted(tag) = ""
    }
    set sortedExpected = ""
    set tag = ""
    for {
        set tag = $order(sorted(tag))
        if tag = "" {
            quit
        }
        set sortedExpected = sortedExpected _ $listbuild(tag)
    }
    do $$$AssertEquals($listtostring(actual), $listtostring(sortedExpected), "Markers in " _ namespace)
}

/// Returns the directory of a fixture in the copy of _data/mode-test/.
ClassMethod GetFixtureDir(name As %String) As %String
{
    return ##class(%File).NormalizeDirectory(name, ..GetFixtureRoot())
}

Method AssertMode(
	moduleName As %String,
	expected As %String)
{
    set module = ##class(%IPM.Storage.Module).NameOpen(moduleName, , .sc)
    if '$$$AssertStatusOK(sc, "Opened " _ moduleName) {
        return
    }
    do $$$AssertEquals(module.Mode, expected, moduleName _ " is in " _ expected _ " mode")
}

/// Returns the markers an Invoke group sets in mode: prefix-none, plus prefix-<tag> for each fixture mode list that includes mode.
ClassMethod GetExpectedMarkers(
	prefix As %String,
	mode As %String) As %List
{
    set expected = $listbuild(prefix _ "-none")
    for tag = "dev", "build", "prod", "devbuild" {
        if ##class(%IPM.General.Mode).Includes(..GetFixtureModes(tag), mode) {
            set expected = expected _ $listbuild(prefix _ "-" _ tag)
        }
    }
    return expected
}

/// Returns the Mode list that fixtures give items tagged tag (dev, build, prod, or devbuild).
ClassMethod GetFixtureModes(tag As %String) As %String
{
    return $case(tag, "devbuild": "dev,build", : tag)
}

/// Asserts that the mode-test-items classes, packages, and globals present are exactly those active in mode.
Method AssertItemsActive(mode As %String)
{
    for name = "Dev", "Build", "Prod", "DevBuild" {
        set active = ##class(%IPM.General.Mode).Includes(..GetFixtureModes($zconvert(name, "L")), mode)
        set present = ##class(%Dictionary.ClassDefinition).%ExistsId("ModeTest." _ name)
        do $$$AssertEquals(present, active, "Class ModeTest." _ name _ " present in " _ mode)
        set present = ##class(%Dictionary.ClassDefinition).%ExistsId("ModeTest.Pkg" _ name _ ".Item")
        do $$$AssertEquals(present, active, "Package ModeTest.Pkg" _ name _ " present in " _ mode)
        set present = ($data(@("^ModeTest." _ name)) > 0)
        do $$$AssertEquals(present, active, "Global ^ModeTest." _ name _ " present in " _ mode)
    }
    do $$$AssertTrue(##class(%Dictionary.ClassDefinition).%ExistsId("ModeTest.Deploy"), "Class ModeTest.Deploy present in " _ mode)
    set present = ##class(%Dictionary.ClassDefinition).%ExistsId("ModeTest.DeployDev")
    do $$$AssertEquals(present, (mode = "dev"), "Class ModeTest.DeployDev present in " _ mode)

    // ModeTest.Nest.PKG loads its directory without the prod-only resources nested in it
    do $$$AssertTrue(##class(%Dictionary.CompiledClass).%ExistsId("ModeTest.Nest.Outer"), "Class ModeTest.Nest.Outer compiled in " _ mode)
    for class = "ModeTest.Nest.Sub.Item", "ModeTest.Nest.Other" {
        set present = ##class(%Dictionary.ClassDefinition).%ExistsId(class)
        do $$$AssertEquals(present, (mode = "prod"), "Class " _ class _ " present in " _ mode)
    }
}

/// Returns ${mgrdir}mode-test/prod.txt, the target of mode-test-items' FileCopy.
ClassMethod GetFileCopyTarget() As %String
{
    return ##class(%File).NormalizeFilename("prod.txt", ..GetOutputDirectory())
}

ClassMethod WebApplicationExists(name As %String) As %Boolean
{
    new $namespace
    set $namespace = "%SYS"
    return ##class(Security.Applications).Exists(name)
}

// ===== Mode selection =====

/// A fresh install stores its mode and runs exactly the Activate Invokes active in it.
Method TestFreshInstallStoresMode()
{
    set appDir = ..GetFixtureDir("app-1.0.0")
    for flag = "-dev", "-build", "-prod", "" {
        set expected = $select(flag = "": "prod", 1: $extract(flag, 2, *))
        for command = "load " _ appDir, "install mode-test 1.0.0" {
            // install shares load's mode handling, so one flag and none cover its plumbing
            if (command [ "install") && (flag '= "-build") && (flag '= "") {
                continue
            }
            do ..Reset()
            do ..AssertShellOK(command _ " " _ flag)
            do ..AssertMode("mode-test", expected)
            set result = ##class(%SQL.Statement).%ExecDirect(, "select DeveloperMode from %IPM_Storage.ModuleItem where Name = ?", "mode-test")
            $$$ThrowSQLIfError(result.%SQLCODE, result.%Message)
            do $$$AssertTrue(result.%Next(.sc), "Found mode-test in SQL")
            $$$ThrowOnError(sc)
            do $$$AssertEquals(result.%Get("DeveloperMode"), (expected = "dev"), "SQL DeveloperMode after " _ command _ " " _ flag)
            do ..AssertMarkers(..GetExpectedMarkers("activate", expected))
        }
    }
}

Method TestModeFlagErrors()
{
    do ..AssertShellFails("load " _ ..GetFixtureDir("app-1.0.0") _ " -dev -build", "Only one of -dev, -build, and -prod can be given.")
    do $$$AssertNotTrue(##class(%IPM.Storage.Module).NameExists("mode-test"), "Two mode flags register no module")
}

Method TestDefaultModifierModeRefused()
{
    do ..AssertShellFails("default-modifiers -set -DMode=build", "The mode cannot be a default modifier.")
}

Method TestModeChangeNeedsForce()
{
    set appDir = ..GetFixtureDir("app-1.0.0")
    do ..AssertShellOK("load " _ appDir _ " -dev")
    do ..AssertShellFails("load " _ appDir _ " -prod", "Run the command again with -force to change it to prod mode")
    do ..AssertMode("mode-test", "dev")
    kill ^IRIS.Temp.ModeTest
    do ..AssertShellOK("load " _ appDir _ " -prod -force")
    do ..AssertMode("mode-test", "prod")
    do ..AssertMarkers(..GetExpectedMarkers("activate", "prod"))

    // Continues: uninstall runs only the new mode's Unconfigure Invokes
    kill ^IRIS.Temp.ModeTest
    do ..AssertShellOK("uninstall mode-test")
    do ..AssertMarkers(..GetExpectedMarkers("unconfigure", "prod"))
}

Method TestPlainReloadKeepsMode()
{
    set appDir = ..GetFixtureDir("app-1.0.0")
    for mode = "dev", "build" {
        do ..Reset()
        do ..AssertShellOK("load " _ appDir _ " -" _ mode)
        do ..AssertShellOK("load " _ appDir)
        do ..AssertMode("mode-test", mode)
        do ..AssertShellOK("load " _ appDir _ " -" _ mode)
        do ..AssertMode("mode-test", mode)
    }
}

/// Repository installs over a dev module fail unless they request dev again or pass -force.
Method TestRepoInstallOverDev()
{
    set appDir = ..GetFixtureDir("app-1.0.0")
    do ..AssertShellOK("load " _ appDir _ " -dev")
    for command = "install mode-test 1.0.0", "reinstall mode-test", "update mode-test", "install mode-test 1.0.0 -prod" {
        do ..AssertShellFails(command, "with -force to switch to prod mode")
    }
    do ..AssertMode("mode-test", "dev")

    // Continues: -dev again replaces it and keeps the root at the filesystem repo's directory
    do ..AssertShellOK("install mode-test 1.0.0 -dev")
    do ..AssertMode("mode-test", "dev")
    set root = ##class(%IPM.Storage.Module).NameOpen("mode-test").Root
    do $$$AssertEquals(##class(%File).NormalizeDirectory(root), ##class(%File).NormalizeDirectory(appDir), "Root stays at the filesystem repo's directory")

    // Continues: -prod -force replaces it, on reinstall and on update
    do ..AssertShellOK("reinstall mode-test -prod -force")
    do ..AssertMode("mode-test", "prod")
    do ..AssertShellOK("load " _ appDir _ " -dev -force")
    do ..AssertShellOK("update mode-test -prod -force")
    do $$$AssertEquals(##class(%IPM.Storage.Module).NameOpen("mode-test").VersionString, "2.0.0", "Updated to 2.0.0")
    do ..AssertMode("mode-test", "prod")
}

Method TestDevFromReadOnlyRepoFails()
{
    do ..CreateFsRepo(1)
    do ..AssertShellFails("install mode-test 1.0.0 -dev", "Repository " _ ..#FsRepo _ " is read-only, so mode-test cannot be installed from it in dev mode")
    do $$$AssertNotTrue(##class(%IPM.Storage.Module).NameExists("mode-test"), "Nothing is installed")
}

Method TestRepoKeepsModeOverBuild()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-1.0.0") _ " -build")
    do ..AssertShellOK("reinstall mode-test")
    do ..AssertMode("mode-test", "build")

    // Continues: a repository update keeps build
    do ..AssertShellOK("update mode-test")
    do $$$AssertEquals(##class(%IPM.Storage.Module).NameOpen("mode-test").VersionString, "2.0.0", "Updated to 2.0.0")
    do ..AssertMode("mode-test", "build")
}

Method TestUpdateStepsGuardByMode()
{
    set message = "Please use the 'update' command instead."
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-1.0.0"))
    do ..AssertShellFails("load " _ ..GetFixtureDir("app-2.0.0"), message)

    do ..Reset()
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-1.0.0") _ " -build")
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-2.0.0"))
    do ..AssertMode("mode-test", "build")
}

// ===== Dependencies =====

Method TestFreshDependencyInheritsMode()
{
    set appDepsDir = ..GetFixtureDir("app-deps-1.0.0")
    for mode = "build", "prod" {
        do ..Reset()
        do ..AssertShellOK("load " _ appDepsDir _ " -" _ mode)
        do ..AssertMode("mode-test-dep", mode)
        do ..AssertMode("mode-test-snap", mode)
    }

    do ..Reset()
    do ..AssertShellOK("load " _ appDepsDir _ " -dev")
    do ..AssertMode("mode-test-app", "dev")
    do ..AssertMode("mode-test-snap", "dev")
    do ..AssertMode("mode-test-dep", "prod")
    set testsLoaded = ##class(%Dictionary.ClassDefinition).%ExistsId("ModeTestDep.Tests.Sample")
    do $$$AssertNotTrue(testsLoaded, "mode-test-dep's unit tests are not loaded")
}

Method TestReadOnlyRepoSnapshotIsProd()
{
    do ..CreateFsRepo(1)
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-deps-1.0.0") _ " -dev")
    do ..AssertMode("mode-test-snap", "prod")
}

Method TestInstalledDependencyKeepsMode()
{
    set appDepsDir = ..GetFixtureDir("app-deps-1.0.0")
    do ..AssertShellOK("load " _ ..GetFixtureDir("dep-1.0.0"))
    do ..AssertShellOK("load " _ appDepsDir _ " -build")
    do ..AssertMode("mode-test-dep", "prod")

    // Continues: changing the parent's mode leaves the dependency's
    do ..AssertShellOK("load " _ appDepsDir _ " -prod -force")
    do ..AssertMode("mode-test-app", "prod")
    do ..AssertMode("mode-test-dep", "prod")

    do ..Reset()
    do ..AssertShellOK("load " _ ..GetFixtureDir("dep-1.0.0") _ " -dev")
    do ..AssertShellOK("load " _ appDepsDir _ " -build")
    do ..AssertMode("mode-test-dep", "dev")
}

Method TestUpgradedDependencyKeepsMode()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-deps-1.0.0") _ " -build")
    do ..AssertShellOK("update mode-test-app -path " _ ..GetFixtureDir("app-deps-2.0.0"))
    do $$$AssertEquals(##class(%IPM.Storage.Module).NameOpen("mode-test-dep").VersionString, "2.0.0", "mode-test-dep updated to 2.0.0")
    do ..AssertMode("mode-test-dep", "build")
}

Method TestDevDependencyUpgradeFails()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("dep-1.0.0") _ " -dev")
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-deps-1.0.0"))
    set message = "Dependency mode-test-dep is installed in dev mode, so it cannot be upgraded."
    do ..AssertShellFails("update mode-test-app -path " _ ..GetFixtureDir("app-deps-2.0.0"), message)

    // Continues: -force on the parent does not reach the dependency
    do ..AssertShellFails("update mode-test-app -path " _ ..GetFixtureDir("app-deps-2.0.0") _ " -force", message)
    do $$$AssertEquals(##class(%IPM.Storage.Module).NameOpen("mode-test-dep").VersionString, "1.0.0", "mode-test-dep stays at 1.0.0")
}

Method TestNestedTestDependencyNotInstalled()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0") _ " -build")
    do ..AssertShellOK("test mode-test-items -only")
    do $$$AssertTrue(##class(%IPM.Storage.Module).NameExists("mode-test-testdep"), "test installs the module's own test dependency")
    do $$$AssertNotTrue(##class(%IPM.Storage.Module).NameExists("mode-test-nested"), "test does not install a dependency's test dependency")

    // Continues: exporting dependencies with tests leaves out the dependency's test dependency
    set files = ..ExtractArtifactFiles(..Package("mode-test-items", "mode-test-items-tests", "-export-deps 1 -include-tests"))
    do $$$AssertTrue(..HasFile(files, "ModeTestTestDep/Marker.cls"), "The artifact has the module's own test dependency")
    do $$$AssertNotTrue(..HasFile(files, "ModeTestNested/Marker.cls"), "The artifact leaves out the dependency's test dependency")
}

// ===== Migration and compatibility =====

Method TestUnmigratedRowKeepsDevOnReload()
{
    set appDir = ..GetFixtureDir("app-1.0.0")
    for legacy = 1, 0 {
        set expected = $select(legacy: "dev", 1: "prod")
        do ..Reset()
        do ..AssertShellOK("load " _ appDir)
        do $$$AssertTrue(##class(%IPM.Storage.Module).NameExists("mode-test", .id), "mode-test is installed")
        do ..MakeUnmigrated(id, legacy)
        set module = ##class(%IPM.Storage.Module).%OpenId(id, , .sc)
        do $$$AssertStatusOK(sc, "Opened mode-test")
        do $$$AssertEquals(module.Mode, expected, "Unmigrated row with DeveloperMode=" _ legacy _ " reads as " _ expected)
        do $$$AssertStatusOK(module.%Reload(), "Reloaded mode-test")
        do $$$AssertEquals(module.Mode, expected, "Reloaded unmigrated row reads as " _ expected)
        kill module
        do ..AssertShellOK("load " _ appDir)
        do $$$AssertEquals(##class(%IPM.Storage.Module).ModeGetStored(id), expected, "A plain load stores " _ expected)
    }

    do ..Reset()
    do ..AssertShellOK("load " _ appDir)
    do $$$AssertTrue(##class(%IPM.Storage.Module).NameExists("mode-test", .id), "mode-test is installed")
    do ..MakeUnmigrated(id, 1)
    set lastUpdated = ##class(%IPM.Storage.Module).LastUpdatedGetStored(id)
    // So a save in the same second would still change it
    hang 1.1
    do ##class(%IPM.Utils.Migration).MigrateModes(0)
    do $$$AssertEquals(##class(%IPM.Storage.Module).ModeGetStored(id), "dev", "MigrateModes stores the mode")
    do $$$AssertEquals(##class(%IPM.Storage.Module).LastUpdatedGetStored(id), lastUpdated, "MigrateModes leaves LastUpdated")
}

/// Makes row id look like one saved before modes existed, with no Mode and LegacyDeveloperMode set to legacy.
ClassMethod MakeUnmigrated(
	id As %String,
	legacy As %Boolean)
{
    set result = ##class(%SQL.Statement).%ExecDirect(, "update %IPM_Storage.ModuleItem set Mode = NULL, LegacyDeveloperMode = ? where %ID = ?", legacy, id)
    $$$ThrowSQLIfError(result.%SQLCODE, result.%Message)
}

Method TestListShowsMode()
{
    set appDir = ..GetFixtureDir("app-1.0.0")
    for step = "-dev:(dev)", "-build -force:(build)", "-prod -force:" {
        set flags = $piece(step, ":", 1)
        set shown = $piece(step, ":", 2)
        do ..AssertShellOK("load " _ appDir _ " " _ flags)
        kill output
        do ##class(%IPM.Utils.Module).BeginCaptureOutput(.cookie)
        set sc = ##class(%IPM.Main).Shell("list mode-test")
        do ##class(%IPM.Utils.Module).EndCaptureOutput(cookie, .output)
        do $$$AssertStatusOK(sc, "list mode-test")
        for label = "(dev)", "(build)" {
            set found = ..OutputContains(.output, label)
            do $$$AssertEquals(found, (label = shown), label _ " shown after load " _ flags)
        }
    }
}

Method TestProcessorSeesDeveloperMode()
{
    set itemsDir = ..GetFixtureDir("items-1.0.0")
    kill ^IRIS.Temp.ModeTest
    do ..AssertShellOK("load " _ itemsDir _ " -dev")
    do $$$AssertTrue($data(^IRIS.Temp.ModeTest($namespace, "processor-devmode-1")), "Processor sees DeveloperMode 1 in dev")
    kill ^IRIS.Temp.ModeTest
    do ..AssertShellOK("load " _ itemsDir _ " -build -force")
    do $$$AssertTrue($data(^IRIS.Temp.ModeTest($namespace, "processor-devmode-0")), "Processor sees DeveloperMode 0 in build")
    do $$$AssertNotTrue($data(^IRIS.Temp.ModeTest($namespace, "processor-devmode-1")), "Processor does not see DeveloperMode 1 in build")
}

// ===== Transactions and history by mode =====

Method TestHistoryRecordsMode()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-1.0.0") _ " -build")
    set filter("Package") = "mode-test"
    set rs = ##class(%IPM.General.History).GetHistory(.filter, , 1)
    do $$$AssertTrue(rs.%Next(.sc), "History entry found")
    $$$ThrowOnError(sc)
    do $$$AssertEquals(rs.%Get("Mode"), "build", "History records the mode")
}

Method TestProdFailureRollsBack()
{
    set compileFailDir = ..GetFixtureDir("compile-fail")
    set sc = ##class(%IPM.Main).Shell("load " _ compileFailDir)
    do $$$AssertStatusNotOK(sc, "Compile failure fails the load")
    do $$$AssertNotTrue(##class(%IPM.Storage.Module).NameExists("mode-test-fail"), "Module is not registered")

    set rs = ##class(%IPM.General.History).GetHistory(,,1)
    do $$$AssertTrue(rs.%Next(.sc), "History entry found")
    $$$ThrowOnError(sc)
    do $$$AssertEquals(rs.%Get("Committed"), 0, "Prod failure is not committed")
}

Method TestDevAndBuildFailureNotRolledBack()
{
    set compileFailDir = ..GetFixtureDir("compile-fail")
    for mode = "dev", "build" {
        do ..Reset()
        set sc = ##class(%IPM.Main).Shell("load " _ compileFailDir _ " -" _ mode)
        do $$$AssertStatusNotOK(sc, "Compile failure fails the load in " _ mode)
        do $$$AssertTrue(##class(%IPM.Storage.Module).NameExists("mode-test-fail"), "Module is registered in " _ mode)
        do ..AssertMode("mode-test-fail", mode)

        set rs = ##class(%IPM.General.History).GetHistory(,,1)
        do $$$AssertTrue(rs.%Next(.sc), "History entry found for " _ mode)
        $$$ThrowOnError(sc)
        do $$$AssertEquals(rs.%Get("Committed"), 1, mode _ " failure is committed")
    }

    // Continues from the failed build install: a forced prod install that fails rolls back to build
    set sc = ##class(%IPM.Main).Shell("load " _ compileFailDir _ " -prod -force")
    do $$$AssertStatusNotOK(sc, "Compile failure fails the load in prod with -force")
    do ..AssertMode("mode-test-fail", "build")
    set rs = ##class(%IPM.General.History).GetHistory(,,1)
    do $$$AssertTrue(rs.%Next(.sc), "History entry found for the forced prod install")
    $$$ThrowOnError(sc)
    do $$$AssertEquals(rs.%Get("Committed"), 0, "Forced prod failure is not committed")

    // Continues: build failure with dependencies leaves both the parent and successful dependencies installed
    do ..Reset()
    set appTwoDepsDir = ..GetFixtureDir("app-two-deps")
    set sc = ##class(%IPM.Main).Shell("load " _ appTwoDepsDir _ " -build")
    do $$$AssertStatusNotOK(sc, "Compile failure of dependency fails the load")
    do $$$AssertTrue(##class(%IPM.Storage.Module).NameExists("mode-test-dep"), "mode-test-dep stays installed")
    do $$$AssertTrue(##class(%IPM.Storage.Module).NameExists("mode-test-two"), "mode-test-two is registered despite failure")
    do $$$AssertTrue(##class(%IPM.Storage.Module).NameExists("mode-test-fail"), "mode-test-fail is registered despite compile failure")
}

Method TestProdDependencyUnderDevParentRollsBack()
{
    set appTwoDepsDir = ..GetFixtureDir("app-two-deps")
    set sc = ##class(%IPM.Main).Shell("load " _ appTwoDepsDir _ " -dev")
    do $$$AssertStatusNotOK(sc, "Compile failure of prod dependency fails the load")
    do $$$AssertNotTrue(##class(%IPM.Storage.Module).NameExists("mode-test-fail"), "mode-test-fail is not registered")
    do $$$AssertTrue(##class(%IPM.Storage.Module).NameExists("mode-test-dep"), "mode-test-dep is registered")
}

// ===== Active Invokes and resources =====

Method TestLoadActivatesExactlyActiveResources()
{
    set itemsDir = ..GetFixtureDir("items-1.0.0")
    for mode = "dev", "build", "prod" {
        do ..Reset()
        do ..AssertShellOK("load " _ itemsDir _ " -" _ mode)
        do ..AssertItemsActive(mode)
        set inProd = (mode = "prod")
        do $$$AssertEquals(##class(%File).Exists(..GetFileCopyTarget()), inProd, "FileCopy target exists in " _ mode)
        do $$$AssertEquals(..WebApplicationExists("/mode-test-prod"), inProd, "/mode-test-prod exists in " _ mode)
        do $$$AssertEquals(##class(%File).DirectoryExists(##class(%File).NormalizeDirectory(..#WheelPackage, ..GetPythonTargetDirectory())), inProd, "Wheel package installed in " _ mode)
        do $$$AssertNotTrue(..WebApplicationExists("/mode-test-scoped"), "/mode-test-scoped does not exist in " _ mode)

        // Continues: unit tests load at install only in dev, and test loads and removes them otherwise
        set inDev = (mode = "dev")
        do $$$AssertEquals(##class(%Dictionary.ClassDefinition).%ExistsId("ModeTestItems.Tests.Sample"), inDev, "Unit tests loaded at install in " _ mode)
        kill ^IRIS.Temp.ModeTest
        do ..AssertShellOK("test mode-test-items -only")
        do $$$AssertTrue($data(^IRIS.Temp.ModeTest($namespace, "unittest-ran")), "Unit tests ran in " _ mode)
        do $$$AssertTrue($data(^IRIS.Temp.ModeTest($namespace, "unittest-subdir-ran")), "A unit test extending a class in its parent directory ran in " _ mode)
        for class = "ModeTestItems.Tests.Sample", "ModeTestItems.Tests.Base", "ModeTestItems.Tests.Sub.Derived" {
            do $$$AssertEquals(##class(%Dictionary.ClassDefinition).%ExistsId(class), inDev, class _ " left after test in " _ mode)
        }
        if 'inDev {
            do ..AssertMode("mode-test-testdep", mode)
        }
    }
}

Method TestPhaseCommandsUseStoredMode()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-1.0.0") _ " -build")
    kill ^IRIS.Temp.ModeTest
    do ..AssertShellOK("mode-test ModePhase")
    do ..AssertMarkers(..GetExpectedMarkers("modephase", "build"))
}

Method TestUninstallRunsEachModulesMode()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-1.0.0") _ " -dev")
    do ..AssertShellOK("load " _ ..GetFixtureDir("parent-1.0.0") _ " -build")
    kill ^IRIS.Temp.ModeTest
    do ..AssertShellOK("uninstall mode-test-parent -recurse")
    do ..AssertMarkers(..GetExpectedMarkers("parent-unconfigure", "build") _ ..GetExpectedMarkers("unconfigure", "dev"))
}

Method TestUninstallRemovesScopedWebApp()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0"))
    // Without -only, so Configure runs and creates the scoped WebApplication
    do ..AssertShellOK("test mode-test-items")
    do $$$AssertTrue(..WebApplicationExists("/mode-test-scoped"), "test creates /mode-test-scoped")
    do ..AssertShellOK("uninstall mode-test-items")
    do $$$AssertNotTrue(..WebApplicationExists("/mode-test-scoped"), "uninstall removes /mode-test-scoped")
}

Method TestForcedModeChangeLeftoversRemoved()
{
    set itemsDir = ..GetFixtureDir("items-1.0.0")
    do ..AssertShellOK("load " _ itemsDir _ " -dev")
    do ..AssertShellOK("load " _ itemsDir _ " -prod -force")
    do ..AssertShellOK("uninstall mode-test-items")
    do $$$AssertNotTrue(##class(%Dictionary.ClassDefinition).%ExistsId("ModeTest.Dev"), "uninstall removes ModeTest.Dev")
    do $$$AssertNotTrue($data(^ModeTest.Dev), "uninstall removes ^ModeTest.Dev")

    do ..Reset()
    do ..AssertShellOK("load " _ itemsDir)
    do ..AssertShellOK("load " _ itemsDir _ " -dev -force")
    do ..AssertShellOK("uninstall mode-test-items")
    do $$$AssertNotTrue(..WebApplicationExists("/mode-test-prod"), "uninstall removes /mode-test-prod")
    do $$$AssertNotTrue(##class(%File).Exists(..GetFileCopyTarget()), "uninstall removes the FileCopy target")
}

Method TestUnknownModeFails()
{
    do ..AssertShellFails("load " _ ..GetModuleDir("mode-test-bad", "resource"), "staging")
    do $$$AssertNotTrue(##class(%IPM.Storage.Module).NameExists("mode-test-bad-resource"), "Nothing is installed")
}

/// Without a transaction, a dev or build install that fails a check must fail before it writes anything.
Method TestSystemRequirementsFailBeforeWrite()
{
    do ..AssertShellFails("load " _ ..GetModuleDir("mode-test-bad", "sysreq") _ " -build", "9999.1")
    do $$$AssertNotTrue(##class(%IPM.Storage.Module).NameExists("mode-test-bad-sysreq"), "Nothing is installed")
    do $$$AssertNotTrue(##class(%Dictionary.ClassDefinition).%ExistsId("ModeTestBad.SysReq"), "No class is loaded")
}

// ===== Inclusion and workspace =====

Method TestSourcesAndProjectOnlyInDev()
{
    set itemsDir = ..GetFixtureDir("items-1.0.0")
    do ..AssertShellOK("load " _ itemsDir _ " -dev")
    do $$$AssertTrue($data(^Sources("MODULE", "mode-test-items")), "Module ^Sources entry in dev")
    for entry = "Dev:1", "DevBuild:1", "Build:0", "Prod:0" {
        set name = "ModeTest." _ $piece(entry, ":", 1)
        set expected = $piece(entry, ":", 2)
        do $$$AssertEquals(($data(^Sources("cls", name)) > 0), expected, "^Sources entry for " _ name _ " in dev")
    }
    do $$$AssertTrue(##class(%Studio.Project).%ExistsId("mode-test-items"), "Studio project created in dev")
    do $$$AssertTrue(..ProjectHasItem("mode-test-items", "ModeTest.Dev.CLS"), "Studio project has ModeTest.Dev")
    do $$$AssertNotTrue(..ProjectHasItem("mode-test-items", "ModeTest.Prod.CLS"), "Studio project does not have ModeTest.Prod")

    do ..Reset()
    do ..AssertShellOK("load " _ itemsDir _ " -build")
    set entries = ..GetSourcesEntries()
    do $$$AssertEquals($listlength(entries), 0, "No ^Sources entries in build: " _ $listtostring(entries))
    do $$$AssertNotTrue(##class(%Studio.Project).%ExistsId("mode-test-items"), "No Studio project in build")

    // A class left over from a prod install stays out of the dev project
    do ..Reset()
    do ..AssertShellOK("load " _ itemsDir)
    do ..AssertShellOK("load " _ itemsDir _ " -dev -force")
    do $$$AssertNotTrue(..ProjectHasItem("mode-test-items", "ModeTest.Prod.CLS"), "Studio project does not have the leftover ModeTest.Prod")
}

Method TestPlainLoadOverDevRecreatesSources()
{
    set itemsDir = ..GetFixtureDir("items-1.0.0")
    do ..AssertShellOK("load " _ itemsDir _ " -dev")
    do ..KillSourcesEntries(1)
    do $$$AssertStatusOK($system.OBJ.Delete("ModeTestItems.Tests.Sample", "-d"), "Deleted the unit test class")
    do ..AssertShellOK("load " _ itemsDir)
    do $$$AssertTrue($data(^Sources("cls", "ModeTest.Dev")), "A plain load recreates the ^Sources entry for ModeTest.Dev")
    do $$$AssertTrue(##class(%Dictionary.ClassDefinition).%ExistsId("ModeTestItems.Tests.Sample"), "A plain load loads the unit tests")
}

Method TestUpdateStepsSeedingByMode()
{
    set app2Dir = ..GetFixtureDir("app-2.0.0")
    for flag = "", "-dev", "-build" {
        do ..Reset()
        set inProd = (flag = "")
        do ..AssertShellOK("load " _ app2Dir _ " " _ flag)
        do $$$AssertEquals(##class(%IPM.Storage.UpdateStep.AnyMember).UpdateClassMethodIdxExists("ModeTest.Update.V2", "SetUpdateStep"), inProd, "2.0.0 step seeded after load " _ flag)
        do $$$AssertNotTrue($data(^IRIS.Temp.ModeTest($namespace, "update-step")), "No update step runs on load " _ flag)
    }

    do ..Reset()
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-1.0.0") _ " -dev")
    do ..AssertShellOK("update mode-test -path " _ app2Dir)
    do ..AssertMode("mode-test", "dev")
    do $$$AssertTrue($data(^IRIS.Temp.ModeTest($namespace, "update-step")), "update over dev runs the 2.0.0 step")
}

Method TestSyncByMode()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0") _ " -build")
    do ..AssertShellFails("sync mode-test-items", "so it cannot be synced")

    // Sync edits source files, so it runs on a copy of the fixture
    do ..Reset()
    set copyDir = ##class(%File).NormalizeDirectory(##class(%File).Construct(..GetOutputDirectory(), "items"))
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(copyDir))
    do $$$AssertTrue(##class(%File).CopyDir(..GetFixtureDir("items-1.0.0"), copyDir, 1), "Copied items-1.0.0 to " _ copyDir)
    do ..AssertShellOK("load " _ copyDir _ " -dev")
    for className = "ModeTest.Dev", "ModeTest.Prod", "ModeTest.PkgProd.Item" {
        do ..WriteClass(copyDir, className, "Edited")
    }
    // Sync ignores Mode, as compiling on save in an editor does
    set sc = ##class(%IPM.Main).Shell("sync mode-test-items")
    do $$$AssertStatusOK(sc, "sync mode-test-items")
    for methodId = "ModeTest.Dev||Edited", "ModeTest.Prod||Edited", "ModeTest.PkgProd.Item||Edited" {
        do $$$AssertTrue(##class(%Dictionary.CompiledMethod).%ExistsId(methodId), "sync compiles the edit " _ methodId)
    }
}

/// Writes the source file of className in the items fixture at root, with a method named methodName if one is given.
ClassMethod WriteClass(
	root As %String,
	className As %String,
	methodName As %String = "")
{
    set path = ##class(%File).NormalizeFilename(##class(%File).Construct(root, "src", "cls", $translate(className, ".", "/") _ ".cls"))
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(path))
    $$$ThrowOnError(stream.Clear())
    do stream.WriteLine("Class " _ className)
    do stream.WriteLine("{")
    if methodName '= "" {
        do stream.WriteLine("")
        do stream.WriteLine("ClassMethod " _ methodName _ "()")
        do stream.WriteLine("{")
        do stream.WriteLine("}")
    }
    do stream.WriteLine("")
    do stream.WriteLine("}")
    $$$ThrowOnError(stream.%Save())
}

// ===== Mappings =====

Method TestMappingsByMode()
{
    set itemsDir = ..GetFixtureDir("items-1.0.0")
    $$$ThrowOnError(##class(%IPM.Test.Utils).CreateNamespace(..#ScratchDB))
    // $listbuild(load flags, resource mappings expected). The unit TestShouldMap covers the other mode and flag combinations.
    set scenarios = $listbuild(
        $listbuild("-build", $listbuild("ModeTest.Nest", "ModeTest.PkgBuild", "ModeTest.PkgDevBuild", "^ModeTest.Build", "^ModeTest.DevBuild")),
        $listbuild("", ""),
        $listbuild("-map", $listbuild("ModeTest.Nest", "ModeTest.PkgProd", "^ModeTest.Prod")))
    set ptr = 0
    while $listnext(scenarios, ptr, scenario) {
        set flags = $listget(scenario, 1)
        set expected = $listget(scenario, 2)
        set command = $zstrip("load " _ itemsDir _ " " _ flags, ">W")
        do ..Reset()
        // Resource mappings are created only for resources a broader mapping sends to another database
        $$$ThrowOnError(##class(%IPM.Utils.Module).AddPackageMapping($namespace, "ModeTest", ..#ScratchDB))
        $$$ThrowOnError(##class(%IPM.Utils.Module).AddGlobalMapping($namespace, "ModeTest.*", ..#ScratchDB))
        do ..KillModeTestGlobals()

        kill output
        set cookie = ""
        do ##class(%IPM.Utils.Module).BeginCaptureOutput(.cookie)
        set sc = ##class(%IPM.Main).Shell(command)
        do ##class(%IPM.Utils.Module).EndCaptureOutput(cookie, .output)
        do $$$AssertStatusOK(sc, command)

        set actual = ..GetResourceMappings()
        do $$$AssertEquals($listtostring(actual), $listtostring(..SortList(expected)), command _ " creates exactly the expected mappings")
        if expected = "" {
            do $$$AssertNotTrue(..OutputContains(.output, "Created mapping for "), command _ " reports no mapping")
        }
        set namePtr = 0
        while $listnext(expected, namePtr, name) {
            set message = "Created mapping for " _ name _ " to database "
            do $$$AssertTrue(..OutputContains(.output, message), command _ " prints '" _ message _ "'")
        }
    }
}

/// Returns the ModeTest* package and global mappings in the current namespace, sorted, without the broader
/// ModeTest and ModeTest.* mappings that TestMappingsByMode creates. Global mappings start with ^.
ClassMethod GetResourceMappings() As %List
{
    new $namespace
    set namespace = $namespace
    set $namespace = "%SYS"
    set names = ""
    for mapClass = "Config.MapPackages", "Config.MapGlobals" {
        set prefix = $select(mapClass = "Config.MapGlobals": "^", 1: "")
        set statement = ##class(%SQL.Statement).%New()
        $$$ThrowOnError(statement.%PrepareClassQuery(mapClass, "List"))
        set result = statement.%Execute(namespace, "ModeTest*")
        $$$ThrowSQLIfError(result.%SQLCODE, result.%Message)
        while result.%Next(.sc) {
            $$$ThrowOnError(sc)
            set name = result.%Get("Name")
            if (name '= "ModeTest") && (name '= "ModeTest.*") {
                set names = names _ $listbuild(prefix _ name)
            }
        }
        $$$ThrowOnError(sc)
    }
    return ..SortList(names)
}

ClassMethod NamespaceExists(name As %String) As %Boolean
{
    new $namespace
    set $namespace = "%SYS"
    return ##class(Config.Namespaces).Exists(name)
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

// ===== Packaging =====

Method TestBuildInstallOfDeployedArtifact()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0") _ " -build")
    do $$$AssertEquals(..GetShowField("mode-test-items", "Deployed"), "", "show has no Deployed line for source code")
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(..GetOutputDirectory()))
    do ..AssertShellOK("makedeployed mode-test-items")
    // package -path names the artifact after the path's last directory
    set packagePath = ##class(%File).NormalizeDirectory("mode-test-items-1.0.0", ..GetOutputDirectory())
    do ..AssertShellOK("package mode-test-items -path " _ packagePath)
    set artifact = ##class(%File).NormalizeFilename("mode-test-items-1.0.0.tgz", ..GetOutputDirectory())
    do $$$AssertTrue(##class(%File).Exists(artifact), "package creates " _ artifact)

    do ..Reset(1)
    do ..AssertShellOK("load " _ artifact _ " -build")
    set deployClass = ##class(%Dictionary.ClassDefinition).%OpenId("ModeTest.Deploy")
    do $$$AssertTrue($isobject(deployClass) && deployClass.Deployed, "ModeTest.Deploy is still deployed")

    // Continues: show reports the mode and the deployed code
    do $$$AssertEquals(..GetShowField("mode-test-items", "Mode"), "build", "show gives the mode of a build install")
    do $$$AssertEquals(..GetShowField("mode-test-items", "Deployed"), "yes", "show reports deployed code")
}

Method TestPackageByMode()
{
    set appDir = ..GetFixtureDir("app-1.0.0")
    do ..AssertShellOK("load " _ appDir)
    set message = "cannot be packaged"
    do ..AssertShellFails("package mode-test", message)
    do ..AssertShellFails("publish mode-test", message)

    set expected("dev") = $listbuild("package-dev", "package-devbuild", "package-none")
    set expected("build") = $listbuild("package-build", "package-devbuild", "package-none")
    for mode = "dev", "build" {
        do ..Reset()
        do ..AssertShellOK("load " _ appDir _ " -" _ mode)
        kill ^IRIS.Temp.ModeTest
        do ..Package("mode-test", "mode-test-" _ mode)
        do ..AssertMarkers(expected(mode), , "package-")
    }
}

Method TestBuildArtifactContents()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0") _ " -build")
    // Packaging must not try to export code resources that are not active in build
    for name = "Dev", "Build", "Prod", "DevBuild" {
        if '##class(%IPM.General.Mode).Includes(..GetFixtureModes($zconvert(name, "L")), "build") {
            for class = "ModeTest." _ name, "ModeTest.Pkg" _ name _ ".Item" {
                if ##class(%Dictionary.ClassDefinition).%ExistsId(class) {
                    $$$ThrowOnError($system.OBJ.Delete(class, "-d"))
                }
            }
            kill @("^ModeTest." _ name)
        }
    }
    set files = ..ExtractArtifactFiles(..Package("mode-test-items", "mode-test-items-1.0.0"))
    for name = "Dev", "Build", "Prod", "DevBuild" {
        set active = ##class(%IPM.General.Mode).Includes(..GetFixtureModes($zconvert(name, "L")), "build")
        for path = "ModeTest/" _ name _ ".cls", "ModeTest/Pkg" _ name _ "/Item.cls", "ModeTest." _ name _ ".xml" {
            do $$$AssertEquals(..HasFile(files, path), active, "Build artifact has " _ path)
        }
    }
    do $$$AssertNotTrue(..HasFile(files, "ModeTest/DeployDev.cls"), "Build artifact does not have ModeTest/DeployDev.cls")
    do $$$AssertTrue(..HasFile(files, "prod.txt"), "Build artifact has the prod FileCopy source")
}

Method TestRepackageFromArtifactSameFiles()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0") _ " -build")
    set first = ..Package("mode-test-items", "first")
    set firstFiles = ..ExtractArtifactFiles(first)
    do ..Reset(1)
    do ..AssertShellOK("load " _ first _ " -build")
    set secondFiles = ..ExtractArtifactFiles(..Package("mode-test-items", "second"))
    do $$$AssertTrue(firstFiles '= "", "The first artifact has files")
    do $$$AssertEquals($listtostring(secondFiles), $listtostring(firstFiles), "Repackaging a build install of an artifact gives the same files")
}

Method TestArtifactAfterTest()
{
    set itemsDir = ..GetFixtureDir("items-1.0.0")
    do ..AssertShellOK("load " _ itemsDir _ " -build")
    do ..AssertShellOK("test mode-test-items -only")
    do ..AssertInstalled("mode-test-testdep", 1, "test installs the test-scoped dependency")
    do ..AssertClassExists("ModeTest.TestScoped", 1, "test loads the Scope=test class")
    do ..LoadTestCodeByHand(itemsDir)
    set files = ..ExtractArtifactFiles(..Package("mode-test-items", "mode-test-items-1.0.0"), .directory)
    for class = "ModeTestItems.Tests.Sample", "ModeTest.TestScoped", "ModeTest.VerifyScoped" {
        do ..AssertClassExists(class, 0, "package deletes " _ class)
        do $$$AssertNotTrue(..HasFile(files, $translate(class, ".", "/") _ ".cls"), "The artifact leaves out " _ class)
    }
    do ..AssertClassExists("ModeTest.Build", 1, "package keeps the build class")
    do ..AssertInstalled("mode-test-testdep", 0, "package uninstalls the test-scoped dependency")
    do ..AssertInstalled("mode-test-testdep-lib", 0, "package uninstalls the test-scoped dependency's own dependency")
    do ..AssertInstalled("mode-test-proc", 1, "package keeps the unscoped dependency")
    set root = $zstrip(##class(%File).NormalizeDirectory(itemsDir), ">", "/\")
    set ptr = 0
    while $listnext(files, ptr, path) {
        do $$$AssertNotTrue(path [ "ModeTestItems/Tests/", "Artifact file " _ path _ " is not a unit test class")
        set stream = ##class(%Stream.FileBinary).%New()
        $$$ThrowOnError(stream.LinkToFile(##class(%File).NormalizeFilename(path, directory)))
        set hasRoot = 0
        // Overlap reads by the root's length so a match across a read boundary is found
        set previous = ""
        while 'stream.AtEnd {
            set chunk = stream.Read(32000)
            if (previous _ chunk) [ root {
                set hasRoot = 1
                quit
            }
            set previous = $extract(chunk, * - $length(root) + 2, *)
        }
        do $$$AssertNotTrue(hasRoot, "Artifact file " _ path _ " does not contain the module root")
    }
}

Method TestDeployedCodeOnlyInBuild()
{
    set itemsDir = ..GetFixtureDir("items-1.0.0")
    do ..AssertShellOK("load " _ itemsDir _ " -build")
    do ..Package("mode-test-items", "build")
    do $$$AssertNotTrue(..IsClassDeployed("ModeTest.Deploy"), "package does not deploy ModeTest.Deploy")
    do ..AssertShellOK("makedeployed mode-test-items")
    do $$$AssertTrue(..IsClassDeployed("ModeTest.Deploy"), "makedeployed in build mode deploys ModeTest.Deploy")

    do ..Reset()
    do ..AssertShellOK("load " _ itemsDir _ " -dev")
    set files = ..ExtractArtifactFiles(..Package("mode-test-items", "dev"))
    for class = "ModeTest.Deploy", "ModeTest.DeployDev" {
        do $$$AssertNotTrue(..IsClassDeployed(class), "A dev package does not deploy " _ class)
    }
    do $$$AssertTrue(..HasFile(files, "ModeTest/Deploy.cls"), "A dev artifact has the source of ModeTest.Deploy")

    // Continues: makedeployed outside build skips with a message
    kill output
    do ##class(%IPM.Utils.Module).BeginCaptureOutput(.cookie)
    set sc = ##class(%IPM.Main).Shell("mode-test-items makedeployed")
    do ##class(%IPM.Utils.Module).EndCaptureOutput(cookie, .output)
    do $$$AssertStatusOK(sc, "makedeployed in dev")
    set message = "mode-test-items is installed in dev mode, so its Deploy=""true"" items are not deployed."
    do $$$AssertTrue(..OutputContains(.output, message), "makedeployed in dev prints '" _ message _ "'")
    do $$$AssertNotTrue(..IsClassDeployed("ModeTest.Deploy"), "makedeployed in dev does not deploy ModeTest.Deploy")
}

Method TestBuildCompilesDeployedWhenDeployedFlagSet()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0") _ " -build")
    set module = ##class(%IPM.Storage.Module).NameOpen("mode-test-items", , .sc)
    $$$ThrowOnError(sc)
    set module.Deployed = 1
    $$$ThrowOnError(module.%Save())
    set compiledBefore = ##class(%Dictionary.CompiledClass).%OpenId("ModeTest.Deploy").TimeChanged
    do ..AssertShellOK("mode-test-items compile")
    set compiledAfter = ##class(%Dictionary.CompiledClass).%OpenId("ModeTest.Deploy").TimeChanged
    do $$$AssertNotEquals(compiledAfter, compiledBefore, "A build compiles ModeTest.Deploy when the module is marked deployed")
}

Method TestExportDepsByMode()
{
    set depDir = ..GetFixtureDir("dep-1.0.0")
    set appDepsDir = ..GetFixtureDir("app-deps-1.0.0")
    do ..AssertShellOK("load " _ depDir)
    do ..AssertShellOK("load " _ appDepsDir _ " -build")
    set message = "Dependency mode-test-dep is installed in prod mode"
    do ..AssertShellFails("package mode-test-app -export-deps 1", message)

    do ..Reset()
    do ..AssertShellOK("load " _ depDir _ " -dev")
    do ..AssertShellOK("load " _ appDepsDir _ " -build")
    set files = ..ExtractArtifactFiles(..Package("mode-test-app", "mode-test-app-1.0.0", "-export-deps 1"))
    do $$$AssertTrue(..HasFile(files, "ModeTestDep/Dev.cls"), "The exported dev dependency has ModeTestDep.Dev")
    do $$$AssertTrue(..HasFile(files, "ModeTestDep/Deploy.cls"), "The exported dev dependency has the source of ModeTestDep.Deploy")

    // Continues: a recursive MakeDeployed deploys only dependencies in build mode
    do ..AssertShellOK("makedeployed mode-test-app -r")
    do $$$AssertNotTrue(..IsClassDeployed("ModeTestDep.Deploy"), "makedeployed -r does not deploy the dev dependency's ModeTestDep.Deploy")
}

/// A full verify packages the module without its verify-scoped class, then installs it in prod mode
/// in the VERIFY namespace and loads that class there.
Method TestVerifyInstallsProdWithScopedResource()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("app-1.0.0") _ " -build")
    kill ^IRIS.Temp.ModeTest
    set verifyNamespace = $namespace _ "-VERIFY"
    do ..AssertShellOK("mode-test verify -DVerify.PreDeleteNamespace=1")
    do $$$AssertTrue($data(^IRIS.Temp.ModeTest(verifyNamespace, "activate-prod")), "verify runs the prod Activate Invoke in " _ verifyNamespace)
    do $$$AssertNotTrue($data(^IRIS.Temp.ModeTest(verifyNamespace, "activate-build")), "verify skips the build Activate Invoke in " _ verifyNamespace)
    do $$$AssertNotTrue(##class(%Dictionary.ClassDefinition).%ExistsId("ModeTest.VerifyHelper"), "The verify-scoped class stays out of " _ $namespace)
    new $namespace
    set namespace = $namespace
    set $namespace = verifyNamespace
    set loaded = ##class(%Dictionary.CompiledClass).%ExistsId("ModeTest.VerifyHelper")
    set $namespace = namespace
    do $$$AssertTrue(loaded, "The verify-scoped class compiles in " _ verifyNamespace)
    do $$$AssertStatusOK(##class(%IPM.Utils.Build).DeleteNamespace(verifyNamespace), "Deleted " _ verifyNamespace)
}

// ===== Unloading test resources =====

Method TestPackageKeepsRequiredScopedDependency()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("testdep-user"))
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0") _ " -build")
    do ..AssertShellOK("test mode-test-items -only")
    do ..Package("mode-test-items", "mode-test-items-1.0.0")
    do ..AssertInstalled("mode-test-testdep", 1, "package keeps a test-scoped dependency another module requires")
    do ..AssertInstalled("mode-test-testdep-lib", 1, "package keeps that dependency's own dependency")
}

Method TestPackageKeepsScopedDependencyRootDeclares()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("scoped-root") _ " -build")
    do ..AssertShellOK("test mode-test-scopedroot -only")
    do ..AssertInstalled("mode-test-testdep", 1, "test installs the test-scoped dependency")
    do ..Package("mode-test-scopedroot", "mode-test-scopedroot-1.0.0")
    do ..AssertInstalled("mode-test-testdep", 0, "package uninstalls the test-scoped dependency")
    do ..AssertInstalled("mode-test-testdep-lib", 1, "package keeps a dependency the root also declares unscoped")
    do ..AssertInstalled("mode-test-globaldep", 1, "package keeps a test-scoped dependency with global scope")
}

Method TestPackageWithoutRepository()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0") _ " -build")
    do ..AssertShellOK("test mode-test-items -only")
    do ..AssertShellOK("repo -delete -name " _ ..#FsRepo)
    // Reinstalling the test-scoped dependency would need the repository
    do ..Package("mode-test-items", "mode-test-items-1.0.0", "-include-tests")
    do ..AssertInstalled("mode-test-testdep", 1, "package -include-tests keeps the test-scoped dependency")
    do ..Package("mode-test-items", "mode-test-items-1.0.0")
    do ..AssertInstalled("mode-test-testdep", 0, "package uninstalls the test-scoped dependency")
}

Method TestDevPackageKeepsTestResources()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0") _ " -dev")
    do ..AssertShellOK("test mode-test-items -only")
    do ..Package("mode-test-items", "mode-test-items-1.0.0")
    do ..AssertClassExists("ModeTestItems.Tests.Sample", 1, "A dev package keeps the unit test class")
    do ..AssertClassExists("ModeTest.TestScoped", 1, "A dev package keeps the Scope=test class")
    do ..AssertInstalled("mode-test-testdep", 1, "A dev package keeps the test-scoped dependency")
}

Method TestIncludeTestsWithoutTestRun()
{
    do ..AssertShellOK("load " _ ..GetFixtureDir("items-1.0.0") _ " -build")
    // ModeTest.TestScoped extends a class of the test-scoped dependency, so it compiles only once that is installed
    set files = ..ExtractArtifactFiles(..Package("mode-test-items", "mode-test-items-1.0.0", "-include-tests"))
    for path = "ModeTest/TestScoped.cls", "ModeTest/VerifyScoped.cls", "ModeTestItems/Tests/Sample.cls" {
        do $$$AssertTrue(..HasFile(files, path), "The artifact has " _ path)
    }
}

/// package-database copies the namespace's whole routines database, so this test packages from a namespace holding
/// only the mode-test modules. Its globals database is separate so the module registry stays mounted during the copy.
Method TestDatabasePackageUnloadsTestResources()
{
    set itemsDir = ..GetFixtureDir("items-1.0.0")
    set outputDir = ..GetOutputDirectory()
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(outputDir))
    do ..DeletePackagingNamespace()
    $$$ThrowOnError(##class(%IPM.Test.Utils).CreateNamespaceWithGlobalsDatabase(..#PackagingNS))
    new $namespace
    set $namespace = ..#PackagingNS
    do ..CreateFsRepo()
    do ..AssertShellOK("load " _ itemsDir _ " -build")
    set expected = ..GetCompiledClasses()
    do ..AssertShellOK("test mode-test-items -only")
    do ..LoadTestCodeByHand(itemsDir)

    do ..AssertShellOK("package-database mode-test-items -path " _ outputDir)
    do $$$AssertEquals($listtostring(..GetCompiledClasses()), $listtostring(expected), "The database copied has the classes of a build install")
    do ..AssertInstalled("mode-test-testdep", 0, "package-database uninstalls the test-scoped dependency")

    // Continues: -include-tests reinstalls the test-scoped dependency and reloads the test classes
    do ..AssertShellOK("package-database mode-test-items -include-tests -path " _ outputDir)
    for class = "ModeTestItems.Tests.Sample", "ModeTest.TestScoped", "ModeTest.VerifyScoped", "ModeTestTestDep.Marker" {
        do $$$AssertTrue(##class(%Dictionary.CompiledClass).%ExistsId(class), "With -include-tests the database copied has " _ class)
    }
}

/// Compiles what test and verify can leave in the namespace beyond what test -only does: a unit test class
/// loaded outside the directory RunTest ran, which /delete misses, and the verify-scoped class that
/// verify -DVerify.InCurrentNamespace=1 loads.
ClassMethod LoadTestCodeByHand(itemsDir As %String)
{
    for file = "tests/ModeTestItems/Tests/Sample.cls", "src/cls/ModeTest/VerifyScoped.cls" {
        $$$ThrowOnError($system.OBJ.Load(itemsDir _ file, "ck-d"))
    }
}

Method AssertInstalled(
	moduleName As %String,
	expected As %Boolean,
	description As %String)
{
    do $$$AssertEquals(##class(%IPM.Storage.Module).NameExists(moduleName), expected, description)
}

Method AssertClassExists(
	className As %String,
	expected As %Boolean,
	description As %String)
{
    do $$$AssertEquals(##class(%Dictionary.ClassDefinition).%ExistsId(className), expected, description)
}

/// Returns the sorted names of the classes compiled in the current namespace, leaving out % classes.
ClassMethod GetCompiledClasses() As %List
{
    set result = ##class(%SQL.Statement).%ExecDirect(, "select ID from %Dictionary.CompiledClass where not (ID %STARTSWITH '%') order by ID")
    $$$ThrowSQLIfError(result.%SQLCODE, result.%Message)
    set names = ""
    while result.%Next(.sc) {
        $$$ThrowOnError(sc)
        set names = names _ $listbuild(result.%Get("ID"))
    }
    $$$ThrowOnError(sc)
    return names
}

/// Deletes the namespace TestDatabasePackageUnloadsTestResources creates and its globals database, whatever part of them exists.
ClassMethod DeletePackagingNamespace()
{
    if ..NamespaceExists(..#PackagingNS) {
        $$$ThrowOnError(##class(%IPM.Test.Utils).DeleteNamespace(..#PackagingNS))
    }
    $$$ThrowOnError(##class(%IPM.Test.Utils).DeleteGlobalsDatabase(..#PackagingNS))
}

/// Packages moduleName with flags to ${mgrdir}mode-test/<artifactName>.tgz and returns the artifact's path.
Method Package(
	moduleName As %String,
	artifactName As %String,
	flags As %String = "") As %String
{
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(..GetOutputDirectory()))
    // package -path names the artifact after the path's last directory
    set packagePath = ##class(%File).NormalizeDirectory(artifactName, ..GetOutputDirectory())
    do ..AssertShellOK($zstrip("package " _ moduleName _ " -path " _ packagePath _ " " _ flags, ">W"))
    return ##class(%File).NormalizeFilename(artifactName _ ".tgz", ..GetOutputDirectory())
}

/// Extracts artifact into a new directory next to it, returned as directory. Returns the sorted paths of its files, relative to directory and with / separators.
ClassMethod ExtractArtifactFiles(
	artifact As %String,
	Output directory As %String) As %List
{
    set name = $piece(##class(%File).GetFilename(artifact), ".tgz", 1)
    set directory = ##class(%File).NormalizeDirectory(name _ "-files", ..GetOutputDirectory())
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(directory))
    $$$ThrowOnError(##class(%IPM.General.Archive).Extract(artifact, directory))
    do ##class(%IPM.Utils.File).FindFiles(directory, , .found)
    set paths = ""
    for i = 1:1:found {
        set paths = paths _ $listbuild($translate($extract($list(found(i), 2), $length(directory) + 1, *), "\", "/"))
    }
    return ..SortList(paths)
}

/// Returns 1 if files, as ExtractArtifactFiles returns them, has a file whose path ends with the path segments in tail.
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

ClassMethod IsClassDeployed(className As %String) As %Boolean
{
    set definition = ##class(%Dictionary.ClassDefinition).%OpenId(className)
    return $isobject(definition) && definition.Deployed
}

}
