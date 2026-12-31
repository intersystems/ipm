/// Tests how export targets, lock files and requirements are read. Uses files in a temporary folder and no network.
Class Test.PM.Unit.PythonDependencies Extends %UnitTest.TestCase
{

Property Directory As %String(MAXLEN = "");

Method OnBeforeOneTest(testName As %String) As %Status
{
    set ..Directory = ##class(%IPM.Utils.File).CreateTempDirectory()
    quit $$$OK
}

Method OnAfterOneTest(testName As %String) As %Status
{
    quit ##class(%IPM.Utils.File).RemoveDirectoryTree(..Directory)
}

/// Writes lines to a file in the test's folder and returns its path.
Method WriteFile(
	name As %String,
	lines... As %String) As %String
{
    set path = ..Directory _ name
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(path))
    for i = 1:1:lines {
        $$$ThrowOnError(stream.WriteLine(lines(i)))
    }
    $$$ThrowOnError(stream.%Save())
    quit path
}

ClassMethod Execute(
	operation As %String,
	input As %DynamicObject) As %DynamicAbstractObject
{
    quit ##class(%IPM.Python.Dependencies).Execute(operation, input)
}

ClassMethod GetTargets(
	versions As %DynamicArray,
	platforms As %DynamicArray) As %DynamicArray
{
    quit ..Execute("targets", {"versions": (versions), "platforms": (platforms)})
}

ClassMethod GetModule(
	requirements As %String = "",
	lock As %String = "") As %DynamicObject
{
    quit {"name": "app", "root": "", "requirements": (requirements), "lock": (lock), "wheels": []}
}

/// Writes a lock file with a compiled package, a Windows-only package and a package without wheels for Python 3.14.
Method WriteLock(environments As %String = "") As %String
{
    set url = "https://example.invalid/"
    set hash = ", hashes = { sha256 = ""00"" } },"
    quit ..WriteFile("pylock.toml", "lock-version = ""1.0""", "created-by = ""test""", "requires-python = "">=3.10""", environments,
        "[[packages]]", "name = ""native""", "version = ""2.0""", "wheels = [",
        "{ url = """ _ url _ "native-2.0-cp310-cp310-manylinux_2_17_x86_64.whl""" _ hash,
        "{ url = """ _ url _ "native-2.0-cp310-cp310-manylinux_2_28_x86_64.whl""" _ hash,
        "{ url = """ _ url _ "native-2.0-cp310-cp310-win_amd64.whl""" _ hash, "]",
        "[[packages]]", "name = ""windows-only""", "version = ""1.0""", "marker = ""sys_platform == 'win32'""", "wheels = [",
        "{ url = """ _ url _ "windows_only-1.0-py3-none-any.whl""" _ hash, "]")
}

Method TestTargets()
{
    set targets = ..GetTargets(["3.10", "3.12"], ["linux-x86_64", "windows-x86_64"])
    do $$$AssertEquals(targets.%Size(), 4, "Every version is combined with every platform")
    set linux = targets.%Get(0)
    do $$$AssertEquals(linux.label, "Python 3.10 on linux-x86_64")
    do $$$AssertEquals(linux.platforms.%Get(0), "manylinux_2_28_x86_64", "The Linux names start from glibc 2.28")
    do $$$AssertTrue(linux.platforms.%ToJSON() [ """manylinux2014_x86_64""", "Older wheels are accepted under their older names")
    do $$$AssertEquals(targets.%Get(1).platforms.%ToJSON(), "[""win_amd64""]")

    set targets = ..GetTargets([], ["manylinux_2_34_aarch64"])
    do $$$AssertEquals(targets.%Get(0).platforms.%Get(0), "manylinux_2_34_aarch64", "A wheel platform tag is accepted")
    do $$$AssertEquals(targets.%Get(0).env."platform_machine", "aarch64")

    set targets = ..GetTargets([], [])
    do $$$AssertEquals(targets.%Size(), 1)
    do $$$AssertTrue(targets.%Get(0).native, "Defaults to this instance")
}

Method TestInvalidTargets()
{
    do ..AssertThrows("targets", {"versions": [], "platforms": ["linux"]}, "Unknown Python platform 'linux'")
    do ..AssertThrows("targets", {"versions": ["312"], "platforms": []}, "Invalid Python version '312'")
}

/// Asserts that an operation throws an error containing expected.
Method AssertThrows(
	operation As %String,
	input As %DynamicObject,
	expected As %String)
{
    try {
        do ..Execute(operation, input)
        do $$$AssertFailure("Expected an error containing: " _ expected)
    } catch ex {
        do $$$AssertTrue(ex.DisplayString() [ expected, "Error contains: " _ expected)
    }
}

Method TestSelectWheels()
{
    set module = ..GetModule(, ..WriteLock())
    set targets = ..GetTargets(["3.10"], ["linux-x86_64", "windows-x86_64"])
    set result = ..Execute("select", {"module": (module), "targets": (targets), "workDir": (..Directory), "sources": {}})
    do $$$AssertEquals(result.gaps.%Size(), 0)
    do $$$AssertEquals(result.files.%Size(), 2, "Each target has wheels to download")
    do $$$AssertTrue(..ReadFile(result.files.%Get(1).path) [ "windows-only==1.0 --hash=sha256:00", "A marker is tested against the target, not this machine")
    do $$$AssertNotTrue(..ReadFile(result.files.%Get(0).path) [ "windows-only")

    set targets = ..GetTargets(["3.10", "3.14"], ["linux-x86_64", "windows-x86_64", "macos-arm64"])
    set result = ..Execute("select", {"module": (module), "targets": (targets), "workDir": (..Directory), "sources": {}})
    do $$$AssertEquals(result.gaps.%Size(), 4, "Every missing wheel is listed")
    do $$$AssertEquals(result.gaps.%Get(0), "native 2.0 has no wheel for Python 3.10 on macos-arm64 (needed by app)")
}

ClassMethod ReadFile(path As %String) As %String
{
    set stream = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(stream.LinkToFile(path))
    set text = stream.Read(, .sc)
    $$$ThrowOnError(sc)
    quit text
}

Method TestLockCoverage()
{
    set module = ..GetModule(, ..WriteLock("environments = [""sys_platform == 'win32'""]"))
    set targets = ..GetTargets(["3.9", "3.10"], ["linux-x86_64", "windows-x86_64"])
    set errors = ..Execute("check", {"modules": [(module)], "targets": (targets), "workDir": (..Directory)}).errors
    do $$$AssertEquals(errors.%Size(), 3, "Only Python 3.10 on Windows is covered")
    do $$$AssertEquals(errors.%Get(0), "The pylock.toml of app does not cover Python 3.9 on linux-x86_64.")
}

Method TestOutdatedLock()
{
    set requirements = ..WriteFile("requirements.txt", "# a comment", "-r more.txt", "windows-only>1; sys_platform == 'win32'")
    do ..WriteFile("more.txt", "native>=2,\", "  <3", "extra-package; sys_platform == 'darwin'")
    set module = ..GetModule(requirements, ..WriteLock())
    set targets = ..GetTargets(["3.10"], ["linux-x86_64"])
    set input = {"modules": [(module)], "targets": (targets), "workDir": (..Directory)}
    do $$$AssertEquals(..Execute("check", input).errors.%ToJSON(), "[]", "A requirement for another platform does not count")

    set input.targets = ..GetTargets(["3.10"], ["windows-x86_64"])
    set errors = ..Execute("check", input).errors
    do $$$AssertEquals(errors.%Size(), 1)
    do $$$AssertTrue(errors.%Get(0) [ "asks for windows-only>1, but it locks 1.0")
}

Method TestLockedRequirements()
{
    set module = ..GetModule(, ..WriteLock())
    set out = ..Directory _ "locked-requirements.txt"
    do ..Execute("locked", {"module": (module), "targets": (..GetTargets([], [])), "out": (out)})
    do $$$AssertTrue(..ReadFile(out) [ "windows-only==1.0 ; sys_platform == ""win32"" --hash=sha256:00", "Markers and hashes are kept")

    set old = ..WriteFile("old.txt", "# ipm: {""requires-python"": ""<3"", ""environments"": []}")
    do $$$AssertNotTrue(..Execute("covers", {"file": (old)}).covers, "Another Python version is not covered")
    set new = ..WriteFile("new.txt", "# ipm: {""requires-python"": "">=3"", ""environments"": []}")
    do $$$AssertTrue(..Execute("covers", {"file": (new)}).covers)
}

Method TestFlagsNamingTargets()
{
    set params("PythonVersions") = "3.12"
    do ##class(%IPM.Python.Exporter).ResolveParameters(.params, 0)
    do $$$AssertEquals(params("ExportPythonDependencies"), 1, "Naming a target turns the export on")
    kill params
    do ##class(%IPM.Python.Exporter).ResolveParameters(.params, 0)
    do $$$AssertEquals(params("ExportPythonDependencies"), 0)
    set params("PythonPlatforms") = "linux-x86_64"
    try {
        do ##class(%IPM.Python.Exporter).ResolveParameters(.params, 1)
        do $$$AssertFailure("Expected an error")
    } catch ex {
        do $$$AssertTrue(ex.DisplayString() [ "cannot be used with -export-python-deps 0")
    }
}

}
