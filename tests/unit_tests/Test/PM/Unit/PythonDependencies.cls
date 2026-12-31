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

/// Runs an operation of the class under test.
ClassMethod Execute(
	operation As %String,
	input As %DynamicObject) As %DynamicAbstractObject
{
    quit ##class(%IPM.Python.Dependencies).Execute(operation, input)
}

/// Returns the export targets for every combination of versions and platforms.
ClassMethod GetTargets(
	versions As %DynamicArray,
	platforms As %DynamicArray) As %DynamicArray
{
    quit ..Execute("targets", {"versions": (versions), "platforms": (platforms)})
}

/// Returns a module's description without declared wheels.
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

/// Returns the contents of a small text file.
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

/// Requirements are copied to a file in another folder, so the relative paths in them become absolute.
Method TestRelativePaths()
{
    do ..WriteFile("limits.txt", "six<1.17")
    do ..WriteFile("local-1.0-py3-none-any.whl", "")
    set requirements = ..WriteFile("requirements.txt", "-c limits.txt", "--find-links=.", "--extra-index-url https://example.invalid/simple", "./local-1.0-py3-none-any.whl", "six")
    set out = ..Directory _ "out.txt"
    set input = {"modules": [(..GetModule(requirements))], "target": (..GetTargets([], []).%Get(0)), "extra": [], "out": (out)}
    do ..Execute("requirements", input)
    set text = ..ReadFile(out)
    do $$$AssertTrue(text [ ("-c """ _ $translate(..Directory, "\", "/") _ "limits.txt"""), "The constraints file has a full path")
    do $$$AssertNotTrue(text [ "--find-links=.", "The wheel folder has a full path")
    do $$$AssertTrue(text [ (..Directory _ "local-1.0-py3-none-any.whl"), "The wheel has a full path")
    do $$$AssertTrue(text [ "--extra-index-url https://example.invalid/simple", "A URL is unchanged")

    do $$$AssertTrue(..Execute("options", {"file": (requirements), "out": (out)}).hasOptions)
    set text = ..ReadFile(out)
    do $$$AssertTrue((text [ "--extra-index-url") && (text [ "--find-links") && (text '[ "six") && (text '[ "limits"), "Only the options that say where to find packages are kept")
}

/// The files that requirements.txt includes are found, except those outside the module's folder.
Method TestIncludedFiles()
{
    $$$ThrowOnError(##class(%IPM.Utils.File).CreateDirectoryChain(..Directory _ "sub"))
    do ..WriteFile("requirements.txt", "-r sub/more.txt  # comment", "--constraint=limits.txt", "-r ../outside.txt", "-r https://example.invalid/r.txt", "six")
    do ..WriteFile("sub/more.txt", "-c ../limits.txt", "-r ./deep.txt", "-r more.txt")
    do ..WriteFile("sub/deep.txt", "lune")
    do ##class(%IPM.Python.Dependencies).GetIncludedFiles(..Directory, "requirements.txt", .found)
    set list = ""
    set file = $order(found(""))
    while file '= "" {
        set list = list _ $listbuild(file)
        set file = $order(found(file))
    }
    do $$$AssertEquals($listtostring(list), "limits.txt,sub/deep.txt,sub/more.txt")
}

/// A lock file gives a requirement on a URL as an archive instead of as wheels.
Method TestWheelFromUrl()
{
    set url = "https://example.invalid/direct-1.0-py3-none-any.whl"
    set lock = ..WriteFile("pylock.toml", "lock-version = ""1.0""", "created-by = ""test""", "[[packages]]", "name = ""direct""", "archive = { url = """ _ url _ """, hashes = { sha256 = ""00"" } }")
    set module = ..GetModule(, lock)
    set targets = ..GetTargets(["3.12"], ["windows-x86_64"])
    set result = ..Execute("select", {"module": (module), "targets": (targets), "workDir": (..Directory), "sources": {}})
    do $$$AssertEquals(result.gaps.%Size(), 0)
    do $$$AssertTrue(..ReadFile(result.files.%Get(0).path) [ ("direct @ " _ url _ " --hash=sha256:00"), "Downloaded from its URL")
    set out = ..Directory _ "locked-requirements.txt"
    do ..Execute("locked", {"module": (module), "targets": (targets), "out": (out)})
    do $$$AssertTrue(..ReadFile(out) [ "direct==1.0 --hash=sha256:00", "Installed by version")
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
