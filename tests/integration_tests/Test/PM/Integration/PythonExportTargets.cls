/// Tests exporting Python dependencies for named targets and installing them without the network.
/// Every test uses packages with small wheels: six, lune, colorama, jinja2 and markupsafe.
Class Test.PM.Integration.PythonExportTargets Extends Test.PM.Integration.Base
{

/// Makes pip fail rather than use the network
Parameter OFFLINE = "-extra-pip-flags ""--no-index""";

Property OutputDirectory As %String(MAXLEN = "");

Method OnBeforeOneTest(testName As %String) As %Status
{
    set ..OutputDirectory = ##class(%IPM.Utils.File).CreateTempDirectory()
    for name = "six", "six.py", "lune", "colorama", "jinja2", "markupsafe", "MarkupSafe" {
        do ##class(Test.PM.Integration.ProcessPythonWheel).PurgePythonPackage(name)
    }
    quit $$$OK
}

Method OnAfterOneTest(testName As %String) As %Status
{
    do $$$AssertStatusOK(##class(%IPM.Utils.File).RemoveDirectoryTree(..OutputDirectory), "Removed the test packages")
    quit ##class(%IPM.Main).Shell("uninstall -all")
}

/// Loads a fixture without installing its Python dependencies.
Method LoadModule(name As %String)
{
    set directory = ..GetModuleDir("python-deps-tests", "export-targets", name)
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load -bypass-py-deps " _ directory), "Loaded " _ name)
}

/// Packages a loaded module and returns the folder the package was extracted into.
Method PackageModule(
	name As %String,
	flags As %String,
	Output tarball As %String) As %String
{
    set tarball = ..OutputDirectory _ name _ ".tgz"
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("package " _ name _ " -only -path " _ ..OutputDirectory _ name _ " " _ flags), "Packaged " _ name)
    set directory = ..OutputDirectory _ "extracted/"
    if ##class(%File).DirectoryExists(directory) {
        $$$ThrowOnError(##class(%IPM.Utils.File).RemoveDirectoryTree(directory))
    }
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(directory))
    do $$$AssertStatusOK(##class(%IPM.General.Archive).Extract(tarball, directory), "Extracted the package")
    quit directory
}

/// Asserts the wheels in the python-wheels folder of directory, given as sorted <name>-<version>-<python tag>-<platform start>.
Method AssertWheels(
	directory As %String,
	expected As %List)
{
    set rs = ##class(%File).FileSetFunc(directory _ "python-wheels", "*.whl")
    $$$ThrowSQLIfError(rs.%SQLCODE, rs.%Message)
    while rs.%Next(.sc) {
        set name = $zconvert(rs.ItemName, "L")
        set platform = $piece($piece($piece(name, ".whl"), "-", 5), "_")
        set found($piece(name, "-", 1, 3) _ "-" _ platform) = ""
    }
    $$$ThrowOnError(sc)
    set actual = ""
    set key = $order(found(""))
    while key '= "" {
        set actual = actual _ $listbuild(key)
        set key = $order(found(key))
    }
    do $$$AssertEquals($listtostring(actual), $listtostring(expected), "The package has the expected wheels")
}

/// Asserts that the only installed version of a Python package is the given one.
Method AssertInstalled(
	name As %String,
	version As %String)
{
    set found = ""
    set target = ##class(%File).NormalizeDirectory("python", $system.Util.ManagerDirectory())
    set path = $zsearch(target _ "*.dist-info")
    while path '= "" {
        set folder = $piece(path, target, 2)
        if $zconvert($piece(folder, "-"), "L") = name {
            set found = found _ $listbuild($piece($piece(folder, "-", 2), ".dist"))
        }
        set path = $zsearch("")
    }
    do $$$AssertEquals($listtostring(found), version, "The installed version of " _ name)
}

/// Returns this instance's Python version as a wheel tag, such as cp312.
Method GetPythonTag() As %String
{
    set info = ##class(%SYS.Python).Import("sys")."version_info"
    quit "cp3" _ info.minor
}

/// A package for one target installs a compiled wheel, and the wheels it depends on, without the network.
Method TestOfflineInstall()
{
    do ..LoadModule("python-targets-dep")
    do ..LoadModule("python-targets-app")
    set directory = ..PackageModule("python-targets-app", "-export-python-deps -export-deps 1", .tarball)
    set markupsafe = "markupsafe-3.0.2-" _ ..GetPythonTag() _ "-manylinux"
    do ..AssertWheels(directory, $listbuild("jinja2-3.1.6-py3-any", markupsafe))
    do ..AssertWheels(directory _ ".modules/m1/", $listbuild(markupsafe))
    do $$$AssertNotTrue(##class(%File).Exists(directory _ "pylock.toml"), "No lock file without named targets")
    do $$$AssertNotTrue(##class(%File).DirectoryExists(..GetModuleDir("python-deps-tests", "export-targets", "python-targets-app") _ "wheels"), "The source folder is unchanged")

    do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ tarball _ " " _ ..#OFFLINE), "Installed without the network")
    do ..AssertInstalled("jinja2", "3.1.6")
    do ..AssertInstalled("markupsafe", "3.0.2")
}

/// Every target's wheels are in the package, including what only Windows needs, and this instance installs its own.
Method TestNamedTargets()
{
    if ..UvIsMissing() {
        do $$$AssertSkipped("uv is not installed")
        quit
    }
    do ..LoadModule("python-targets-dep")
    do ..LoadModule("python-targets-app")
    set python = "3." _ $piece(..GetPythonTag(), "cp3", 2)
    set platform = $select($system.Version.GetPlatform() [ "ARM": "linux-arm64", 1: "linux-x86_64")
    set directory = ..PackageModule("python-targets-app", "-export-deps 1 -python-versions " _ python _ " -python-platforms windows-x86_64," _ platform, .tarball)
    set markupsafe = "markupsafe-3.0.2-" _ ..GetPythonTag()
    do ..AssertWheels(directory, $listbuild("colorama-0.4.6-py2.py3-any", "jinja2-3.1.6-py3-any", markupsafe _ "-manylinux", markupsafe _ "-win"))
    do $$$AssertTrue(##class(%File).Exists(directory _ "pylock.toml"), "The package has a lock file")
    do $$$AssertTrue(##class(%File).Exists(directory _ ".modules/m1/pylock.toml"), "The dependency has its own lock file")
    do $$$AssertNotTrue(##class(%File).Exists(..GetModuleDir("python-deps-tests", "export-targets", "python-targets-app") _ "pylock.toml"), "The source folder is unchanged")

    do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ tarball _ " " _ ..#OFFLINE), "Installed without the network")
    do ..AssertInstalled("jinja2", "3.1.6")
    do ..AssertInstalled("markupsafe", "3.0.2")
}

/// Returns 1 if the exporter would not find uv on this machine.
Method UvIsMissing() As %Boolean
{
    set output = ##class(%Stream.TmpCharacter).%New()
    set cwd = ..OutputDirectory
    quit $$$ISERR(##class(%IPM.Utils.Module).RunCommand(cwd, $listbuild("uv", "--version"), .output, .output)) && $$$ISERR(##class(%IPM.Utils.Module).RunCommand(cwd, $listbuild("python3", "-m", "uv", "--version"), .output, .output))
}

/// Without uv, pip leaves out what only another target needs. The exporter finds it from the wheels' metadata.
Method TestPipFallback()
{
    do ..LoadModule("python-targets-dep")
    do ..LoadModule("python-targets-app")
    set modules = ##class(%ListOfObjects).%New()
    set app = ##class(%IPM.Storage.Module).NameOpen("python-targets-app")
    $$$ThrowOnError(modules.Insert(app))
    set params("PythonVersions") = "3.10"
    set params("PythonPlatforms") = "windows-x86_64"
    set exporter = ##class(Test.PM.Integration.PythonExporterWithoutUv).%New(modules, ##class(%ListOfObjects).%New(), .params)
    if '$isobject(exporter) {
        $$$ThrowStatus(%objlasterror)
    }
    do exporter.Run()
    set directory = ..OutputDirectory _ "app/"
    do exporter.CopyTo(app, directory)
    set rs = ##class(%File).FileSetFunc(directory _ "python-wheels", "*.whl")
    $$$ThrowSQLIfError(rs.%SQLCODE, rs.%Message)
    while rs.%Next(.sc) {
        set found($zconvert($piece(rs.ItemName, "-"), "L")) = rs.ItemName
    }
    $$$ThrowOnError(sc)
    do $$$AssertTrue($get(found("markupsafe")) [ "cp310-win_amd64", "The compiled wheel is for the target")
    do $$$AssertTrue($data(found("colorama")), "The Windows-only package is included")
    do $$$AssertNotTrue(##class(%File).Exists(directory _ "pylock.toml"), "pip generates no lock file")
}

/// Writes a module with a requirements.txt and declared wheels to its own folder, loads it and returns the folder.
Method LoadNewModule(
	name As %String,
	requirements As %List,
	wheels As %List = "") As %String
{
    set directory = ##class(%File).NormalizeDirectory(..OutputDirectory _ "source-" _ name)
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(directory))
    set resources = ""
    set pointer = 0
    while $listnext(wheels, pointer, wheel) {
        do ##class(%IPM.Test.Utils).WriteWheel(directory _ "wheels", wheel)
        set resources = resources _ "<PythonWheel Name=""" _ wheel _ """/>"
    }
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(directory _ "module.xml"))
    $$$ThrowOnError(stream.Write("<Export generator=""IRIS"" version=""26""><Document name=""" _ name _ ".ZPM""><Module><Name>" _ name _ "</Name><Version>1.0.0</Version><Packaging>module</Packaging>" _ resources _ "</Module></Document></Export>"))
    $$$ThrowOnError(stream.%Save())
    if requirements '= "" {
        set stream = ##class(%Stream.FileCharacter).%New()
        $$$ThrowOnError(stream.LinkToFile(directory _ "requirements.txt"))
        $$$ThrowOnError(stream.Write($listtostring(requirements, $char(10)) _ $char(10)))
        $$$ThrowOnError(stream.%Save())
    }
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load -bypass-py-deps " _ directory), "Loaded " _ name)
    quit directory
}

/// A module declares a wheel for each platform. Each target and this instance use the one that fits.
Method TestWheelPerPlatform()
{
    set arch = $select($system.Version.GetPlatform() [ "ARM": "aarch64", 1: "x86_64")
    set wheels = $listbuild("platform_test-1.0-py3-none-win_amd64.whl", "platform_test-1.0-py3-none-manylinux_2_17_" _ arch _ ".whl")
    do ..LoadNewModule("python-per-platform", "", wheels)
    do ..AssertInstalled("platform_test", "1.0")
    do ##class(Test.PM.Integration.ProcessPythonWheel).PurgePythonPackage("platform_test")
    do ..PackageModule("python-per-platform", "-python-platforms windows-x86_64,manylinux_2_28_" _ arch, .tarball)
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ tarball _ " " _ ..#OFFLINE), "Installed without the network")
    do ..AssertInstalled("platform_test", "1.0")
    do ##class(Test.PM.Integration.ProcessPythonWheel).PurgePythonPackage("platform_test")
}

/// A wheel that requirements.txt gives as a path is packaged at that path, with and without a generated lock file.
Method TestLocalWheelPath()
{
    set directory = ..LoadNewModule("python-local-path", $listbuild("./vendor/path_test-1.0-py3-none-any.whl"))
    do ##class(%IPM.Test.Utils).WriteWheel(directory _ "vendor", "path_test-1.0-py3-none-any.whl")
    for flags = "-export-python-deps", "-python-platforms linux-x86_64,linux-arm64" {
        set packaged = ..PackageModule("python-local-path", flags, .tarball)
        do $$$AssertTrue(##class(%File).Exists(packaged _ "vendor/path_test-1.0-py3-none-any.whl"), "The wheel is at its own path")
        do ..AssertWheels(packaged, $listbuild("path_test-1.0-py3-any"))
        do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
        do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ tarball _ " " _ ..#OFFLINE), "Installed without the network")
        do ..AssertInstalled("path_test", "1.0")
        do ##class(Test.PM.Integration.ProcessPythonWheel).PurgePythonPackage("path_test")
        do $$$AssertStatusOK(##class(%IPM.Main).Shell("load -bypass-py-deps " _ directory))
    }
}

/// Hashes in one module's requirements.txt do not apply to its declared wheel or to installing without the network.
Method TestHashedRequirements()
{
    set hash = "4721f391ed90541fddacab5acf947aa0d3dc7d27b2e1e8eda2be8970586c3274"
    do ..LoadNewModule("python-hashed", $listbuild("six==1.17.0 --hash=sha256:" _ hash), $listbuild("hash_test-1.0-py3-none-any.whl"))
    do ##class(Test.PM.Integration.ProcessPythonWheel).PurgePythonPackage("hash_test")
    set packaged = ..PackageModule("python-hashed", "-export-python-deps", .tarball)
    do ..AssertWheels(packaged, $listbuild("six-1.17.0-py2.py3-any"))
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ tarball _ " " _ ..#OFFLINE), "Installed without the network")
    do ..AssertInstalled("six", "1.17.0")
    do ..AssertInstalled("hash_test", "1.0")
    do ##class(Test.PM.Integration.ProcessPythonWheel).PurgePythonPackage("hash_test")
}

/// pip obeys the constraints file that requirements.txt names, and the package includes it.
Method TestConstraintsFile()
{
    do ..LoadModule("python-constrained")
    set directory = ..PackageModule("python-constrained", "-export-python-deps", .tarball)
    do ..AssertWheels(directory, $listbuild("six-1.16.0-py2.py3-any"))
    do $$$AssertTrue(##class(%File).Exists(directory _ "constraints.txt"), "The constraints file is in the package")
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ tarball _ " " _ ..#OFFLINE), "Installed without the network")
    do ..AssertInstalled("six", "1.16.0")
}

/// A module that was installed from a package without a lock file can be exported again for named targets.
Method TestExportAgain()
{
    do ..LoadModule("python-targets-dep")
    set directory = ..PackageModule("python-targets-dep", "-export-python-deps")
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ directory _ " " _ ..#OFFLINE), "Installed the first package")
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("package python-targets-dep -only -path " _ ..OutputDirectory _ "again -python-versions 3." _ $extract(..GetPythonTag(), 4, *)), "Exported it again")
}

/// Packaging a module that was installed from a package keeps its exported wheels, unless the export is turned off.
Method TestPackageAgain()
{
    do ..LoadModule("python-targets-dep")
    do ..PackageModule("python-targets-dep", "-export-python-deps", .tarball)
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ tarball _ " " _ ..#OFFLINE), "Installed the first package")
    set directory = ..PackageModule("python-targets-dep", "")
    do ..AssertWheels(directory, $listbuild("markupsafe-3.0.2-" _ ..GetPythonTag() _ "-manylinux"))
    set directory = ..PackageModule("python-targets-dep", "-DExportPythonDependencies=0")
    do $$$AssertNotTrue(##class(%File).DirectoryExists(directory _ "python-wheels"), "The wheels are left out")
}

/// macOS for x86_64 has the most platform tags of any target.
Method TestMacPlatform()
{
    do ..LoadModule("python-targets-dep")
    set directory = ..PackageModule("python-targets-dep", "-python-versions 3.12 -python-platforms macosx_13_0_x86_64")
    do ..AssertWheels(directory, $listbuild("markupsafe-3.0.2-cp312-macosx"))
}

/// A lock file that leaves out what one of its packages needs fails the export, because pip would refuse to install it.
Method TestIncompleteLockFile()
{
    set directory = ..LoadNewModule("python-incomplete-lock", $listbuild("lock-test"))
    set wheel = ##class(%IPM.Test.Utils).WriteWheel(directory _ "vendor", "lock_test-1.0-py3-none-any.whl", "six")
    set wheelStream = ##class(%Stream.FileBinary).%New()
    $$$ThrowOnError(wheelStream.LinkToFile(wheel))
    set hash = $zconvert(##class(%xsd.hexBinary).LogicalToXSD($system.Encryption.SHAHashStream(256, wheelStream, .sc)), "L")
    $$$ThrowOnError(sc)
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(directory _ "pylock.toml"))
    for line = "lock-version = ""1.0""", "created-by = ""test""", "[[packages]]", "name = ""lock-test""", "version = ""1.0""", "wheels = [{ path = ""vendor/lock_test-1.0-py3-none-any.whl"", hashes = { sha256 = """ _ hash _ """ } }]" {
        $$$ThrowOnError(stream.WriteLine(line))
    }
    $$$ThrowOnError(stream.%Save())
    set sc = ##class(%IPM.Main).Shell("package python-incomplete-lock -only -export-python-deps")
    do $$$AssertStatusNotOK(sc, "An incomplete lock file fails the export")
    do $$$AssertTrue($system.Status.GetErrorText(sc) [ "lock-test needs six", "The error says what is missing")
}

/// With -bypass-py-deps, a package whose locked requirements do not cover this instance still installs.
Method TestBypassUncoveredLock()
{
    do ..LoadModule("python-locked")
    set directory = ..PackageModule("python-locked", "-export-python-deps")
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
    do $$$AssertTrue(##class(%File).Delete(directory _ "requirements.txt"), "Removed requirements.txt from the package")
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(directory _ "python-wheels/locked-requirements.txt"))
    $$$ThrowOnError(stream.Rewind())
    $$$ThrowOnError(stream.Clear())
    $$$ThrowOnError(stream.WriteLine("# ipm: {""requires-python"": ""<3"", ""environments"": []}"))
    $$$ThrowOnError(stream.%Save())
    set sc = ##class(%IPM.Main).Shell("load " _ directory)
    do $$$AssertStatusNotOK(sc, "Fails without the flag")
    do $$$AssertTrue($system.Status.GetErrorText(sc) [ "do not support Python", "The error says why")
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load -bypass-py-deps " _ directory), "Installs with the flag")
}

/// The wheels in a package for another platform do not fit this one, so installing uses the network.
Method TestFallBackToNetwork()
{
    do ..LoadModule("python-targets-dep")
    do ..PackageModule("python-targets-dep", "-python-platforms windows-x86_64", .tarball)
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
    do $$$AssertStatusNotOK(##class(%IPM.Main).Shell("load " _ tarball _ " " _ ..#OFFLINE), "Fails without the network")
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ tarball), "Installs with the network")
    do ..AssertInstalled("markupsafe", "3.0.2")
}

/// A declared wheel is used even though the network has a newer version of it.
Method TestDeclaredWheelHasPriority()
{
    set directory = ..GetModuleDir("python-deps-tests", "export-targets", "python-declared-wheel")
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ directory), "Loaded with the network available")
    do ..AssertInstalled("lune", "1.6.2")
    set packaged = ..PackageModule("python-declared-wheel", "-python-platforms linux-x86_64,windows-x86_64")
    do $$$AssertTrue(##class(%File).Exists(packaged _ "wheels/lune-1.6.2-py3-none-any.whl"), "The declared wheel is in the package")
    do ..AssertWheels(packaged, "")
}

/// A declared wheel that is missing from the package fails the install instead of being skipped.
Method TestMissingDeclaredWheel()
{
    set source = ..GetModuleDir("python-deps-tests", "export-targets", "python-declared-wheel")
    set directory = ..OutputDirectory _ "missing/"
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(directory))
    $$$ThrowOnError(##class(%IPM.Utils.File).CopyFile(source _ "module.xml", directory _ "module.xml"))
    set sc = ##class(%IPM.Main).Shell("load " _ directory)
    do $$$AssertStatusNotOK(sc, "A missing wheel fails the install")
    do $$$AssertTrue($system.Status.GetErrorText(sc) [ "lune-1.6.2-py3-none-any.whl", "The error names the wheel")
}

/// Packaging fails when two modules in the package need different versions, and only warns about one outside it.
Method TestConflictBetweenModules()
{
    do ..LoadModule("python-conflict-dep")
    do ..LoadModule("python-conflict-app")
    for flags = "-export-python-deps", "-python-platforms linux-x86_64" {
        set sc = ##class(%IPM.Main).Shell("package python-conflict-app -only -export-deps 1 " _ flags)
        do $$$AssertStatusNotOK(sc, "Conflicting requirements fail the export with " _ flags)
        do $$$AssertTrue($system.Status.GetErrorText(sc) [ "six", "The error names the Python package")
    }

    $$$ThrowOnError(##class(%IPM.Utils.Module).BeginCaptureOutput(.cookie))
    set packageStatus = ##class(%IPM.Main).Shell("package python-conflict-app -only -export-python-deps")
    $$$ThrowOnError(##class(%IPM.Utils.Module).EndCaptureOutput(cookie, .lines))
    set output = ""
    set line = $order(lines(""))
    while line '= "" {
        set output = output _ lines(line)
        set line = $order(lines(line))
    }
    do $$$AssertStatusOK(packageStatus, "A dependency outside the package does not fail the export")
    do $$$AssertTrue(output [ "python-conflict-dep, which is not in this package, needs six<1.17", "The conflict is a warning")
}

/// An existing lock file decides the versions, and one that requirements.txt has moved on from fails the export.
Method TestExistingLockFile()
{
    do ..LoadModule("python-locked")
    set directory = ..PackageModule("python-locked", "-export-python-deps", .tarball)
    do ..AssertWheels(directory, $listbuild("six-1.17.0-py2.py3-any"))
    do $$$AssertTrue(##class(%File).Exists(directory _ "pylock.toml"), "The lock file is in the package")
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("uninstall -all"))
    do $$$AssertStatusOK(##class(%IPM.Main).Shell("load " _ tarball _ " " _ ..#OFFLINE), "Installed without the network")
    do ..AssertInstalled("six", "1.17.0")

    do ..LoadModule("python-outdated-lock")
    set sc = ##class(%IPM.Main).Shell("package python-outdated-lock -only -export-python-deps")
    do $$$AssertStatusNotOK(sc, "An outdated lock file fails the export")
    do $$$AssertTrue($system.Status.GetErrorText(sc) [ "requirements.txt asks for six<1.17, but it locks 1.17.0", "The error says what is outdated")
}

}
