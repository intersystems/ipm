Class Test.PM.Unit.Mode Extends %UnitTest.TestCase
{

Method TestModeList()
{
    set validCases = $listbuild("", "dev", "build,prod")
    set ptr = 0
    while $listnext(validCases, ptr, value) {
        do $$$AssertStatusOK(##class(%IPM.DataType.ModeList).IsValid(value), value)
    }

    set invalidCases = $listbuild("test", "dev,deploy", "dev,", ",dev", "Dev, BUILD")
    set ptr = 0
    while $listnext(invalidCases, ptr, value) {
        do $$$AssertStatusNotOK(##class(%IPM.DataType.ModeList).IsValid(value), value)
    }

    set text = $system.Status.GetErrorText(##class(%IPM.DataType.ModeList).IsValid("dev,deploy"))
    do $$$AssertTrue(text [ "deploy", text)
    do $$$AssertEquals(##class(%IPM.DataType.ModeList).XSDToLogical(" Dev , BUILD "), "dev,build")
}

Method TestIncludes()
{
    do $$$AssertTrue(##class(%IPM.General.Mode).Includes("", "dev"))
    do $$$AssertTrue(##class(%IPM.General.Mode).Includes("dev,build", "build"))
    do $$$AssertNotTrue(##class(%IPM.General.Mode).Includes("build", "dev"))
    do $$$AssertNotTrue(##class(%IPM.General.Mode).Includes("build,prod", "dev"))
}

Method TestInherit()
{
    do $$$AssertEquals(##class(%IPM.General.Mode).Inherit("prod", 1), "prod")
    do $$$AssertEquals(##class(%IPM.General.Mode).Inherit("build", 0), "build")
    do $$$AssertEquals(##class(%IPM.General.Mode).Inherit("build", 1), "build")
    do $$$AssertEquals(##class(%IPM.General.Mode).Inherit("dev", 0), "prod")
    do $$$AssertEquals(##class(%IPM.General.Mode).Inherit("dev", 1), "dev")
}

Method AssertTopLevelThrows(
	expectedText As %String,
	installed,
	requested As %String,
	force As %Boolean,
	fromRepository As %Boolean,
	readOnly As %Boolean = 0,
	permitDowngrade As %Boolean = 0,
	name As %String = "",
	repository As %String = "") [ Private ]
{
    set thrown = 0
    try {
        do ##class(%IPM.General.Mode).ChooseTopLevel(installed, requested, force, fromRepository, readOnly, permitDowngrade, name, repository)
    } catch ex {
        set thrown = 1
        set text = $system.Status.GetErrorText(ex.AsStatus())
        do $$$AssertTrue(text [ expectedText, "Expected '" _ expectedText _ "' in: " _ text)
    }
    do $$$AssertTrue(thrown, "Expected %IPM.General.Mode:ChooseTopLevel() to throw")
}

Method TestChooseTopLevel()
{
    // fresh, no request
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel("", "", 0, 0), "prod")
    // fresh, BUILD
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel("", "BUILD", 0, 0), "build")

    // installed build, no request
    set installed = {"Name":"mode-test","Mode":"build"}
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "", 0, 0), "build")
    // installed build, build
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "build", 0, 0), "build")

    // installed with Mode="", no request
    set installed = {"Name":"mode-test","Mode":""}
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "", 0, 0), "prod")

    // installed dev, build
    set installed = {"Name":"mode-test","Mode":"dev"}
    do ..AssertTopLevelThrows("mode-test is installed in dev mode. Run the command again with -force to change it to build mode and keep what dev mode installed, or uninstall mode-test first for a clean switch.", installed, "build", 0, 0)
    // the same with -force
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "build", 1, 0), "build")

    do ..AssertTopLevelThrows("Invalid mode 'bogus'. Use dev, build, or prod.", "", "bogus", 0, 0)
    do ..AssertTopLevelThrows("Invalid mode 'dev,build'. Use dev, build, or prod.", "", "dev,build", 0, 0)
}

Method TestChooseGuard()
{
    set installed = {"Name":"mode-test","Mode":"dev"}
    set guardText = "mode-test is installed in dev mode, and installing it from a repository replaces its working copy. Run the command again with -dev to stay in dev mode, with -force to switch to prod mode and keep what dev mode installed, or uninstall mode-test first for a clean install."

    // no request
    do ..AssertTopLevelThrows(guardText, installed, "", 0, 1)
    // prod
    do ..AssertTopLevelThrows(guardText, installed, "prod", 0, 1)
    // build names build as the mode -force switches to
    do ..AssertTopLevelThrows("with -force to switch to build mode", installed, "build", 0, 1)
    // prod with -force
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "prod", 1, 1), "prod")
    // -force alone switches to prod
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "", 1, 1), "prod")
    // dev
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "dev", 0, 1), "dev")
    // downgrades permitted
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "", 0, 1, 0, 1), "dev")
    // load <dir>
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "", 0, 0), "dev")

    // module named zpm
    set installed = {"Name":"zpm","Mode":"dev"}
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "", 0, 1), "dev")
}

Method TestChooseReadOnly()
{
    set readOnlyText = "Repository ro is read-only, so mode-test cannot be installed from it in dev mode. Run the command again with -prod or -build, or load mode-test from its working copy with -dev."

    // the name comes from the installed module
    set installed = {"Name":"mode-test"}
    do ..AssertTopLevelThrows(readOnlyText, installed, "dev", 0, 1, 1, 0, "", "ro")

    // nothing installed, so the name comes from the argument
    do ..AssertTopLevelThrows(readOnlyText, "", "dev", 0, 1, 1, 0, "mode-test", "ro")

    // installed dev, no request, downgrades permitted: only a requested dev mode is checked
    set installed = {"Name":"mode-test","Mode":"dev"}
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseTopLevel(installed, "", 0, 1, 1, 1), "dev")
}

Method TestChooseForDependency()
{
    // fresh
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseForDependency("", "build", 0, 0), "build")
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseForDependency("", "prod", 0, 0), "prod")
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseForDependency("", "dev", 0, 0), "prod")
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseForDependency("", "dev", 0, 1), "dev")

    // installed prod under build
    set installed = {"Name":"mode-test","Mode":"prod"}
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseForDependency(installed, "build", 0, 0), "prod")

    // installed dev, upgrade
    set installed = {"Name":"mode-test","Mode":"dev"}
    set thrown = 0
    try {
        do ##class(%IPM.General.Mode).ChooseForDependency(installed, "build", 1, 0)
    } catch ex {
        set thrown = 1
        set text = $system.Status.GetErrorText(ex.AsStatus())
        set expectedText = "Dependency mode-test is installed in dev mode, so it cannot be upgraded. Load the newer version from mode-test's working copy first, or uninstall mode-test."
        do $$$AssertTrue(text [ expectedText, "Expected '" _ expectedText _ "' in: " _ text)
    }
    do $$$AssertTrue(thrown, "Expected %IPM.General.Mode:ChooseForDependency() to throw")

    // installed dev, no upgrade
    do $$$AssertEquals(##class(%IPM.General.Mode).ChooseForDependency(installed, "build", 0, 0), "dev")
}

Method TestIsUpgrade()
{
    do $$$AssertNotTrue(##class(%IPM.General.Mode).IsUpgrade("", "1.0.0", 0), "A fresh install")
    set installed = {"Name":"mode-test","VersionString":"1.0.0"}
    do $$$AssertTrue(##class(%IPM.General.Mode).IsUpgrade(installed, "2.0.0", 1), "Another version")
    do $$$AssertNotTrue(##class(%IPM.General.Mode).IsUpgrade(installed, "1.0.0", 0), "The same release")
    set installed = {"Name":"mode-test","VersionString":"1.0.0+snapshot"}
    do $$$AssertTrue(##class(%IPM.General.Mode).IsUpgrade(installed, "1.0.0+snapshot", 0), "The same snapshot from a remote repository")
    do $$$AssertNotTrue(##class(%IPM.General.Mode).IsUpgrade(installed, "1.0.0+snapshot", 1), "The same snapshot loaded in place")
}

Method TestIsLocked()
{
    set module = ##class(%IPM.Storage.Module).%New()
    set module.Mode = "dev"
    do $$$AssertEquals(module.IsLocked(), 0)
    set module.Mode = "build"
    do $$$AssertEquals(module.IsLocked(), 1)
    set module.Mode = "prod"
    do $$$AssertEquals(module.IsLocked(), 1)
}

Method TestDeveloperModeSet()
{
    set module = ##class(%IPM.Storage.Module).%New()
    set module.Mode = "build"
    set module.DeveloperMode = 1
    do $$$AssertEquals(module.Mode, "dev")

    set module.Mode = "dev"
    set module.DeveloperMode = 0
    do $$$AssertEquals(module.Mode, "prod")

    set module.Mode = "build"
    set module.DeveloperMode = 0
    do $$$AssertEquals(module.Mode, "build")

    set module.Mode = "dev"
    do $$$AssertStatusOK(module.Lock())
    do $$$AssertEquals(module.Mode, "prod")
}

Method TestIsActive()
{
    set module = ##class(%IPM.Storage.Module).%New()
    set module.Mode = "dev"
    set module.Lifecycle = ##class(%IPM.Lifecycle.Module).%New(module)
    set module.Lifecycle.PhaseList = $listbuild("Reload")

    set buildOnly = ##class(%IPM.Storage.ResourceReference).%New()
    set buildOnly.Mode = "build"
    set buildOnly.Module = module
    do $$$AssertEquals(buildOnly.IsActive("Reload"), 0, "Mode=build is inactive in a dev install")

    set prodTest = ##class(%IPM.Storage.ResourceReference).%New()
    set prodTest.Mode = "prod"
    set prodTest.Scope = "test"
    set prodTest.Module = module
    do $$$AssertEquals(prodTest.IsActive("Clean"), 1, "Clean is active whatever the mode and scope")
    do $$$AssertEquals(prodTest.IsActive("clean"), 1, "Clean matches case-insensitively")

    set devTest = ##class(%IPM.Storage.ResourceReference).%New()
    set devTest.Mode = "dev"
    set devTest.Scope = "test"
    set devTest.Module = module
    do $$$AssertEquals(devTest.IsActive("Reload"), 0, "Scope=test is out of scope in Reload")
    do $$$AssertEquals(devTest.IsActive("Test", .inCurrentPhase), 1, "Scope=test is in scope in Test")
    do $$$AssertEquals(inCurrentPhase, 1, "Test is the scope's own phase")
    set module.Mode = "prod"
    do $$$AssertEquals(devTest.IsActive("Test"), 0, "Mode=dev is inactive in a prod install even in scope")
}

Method TestVerifyScopeOnlyInVerifyPhase()
{
    set module = ##class(%IPM.Storage.Module).%New()
    set module.Mode = "build"
    set module.Lifecycle = ##class(%IPM.Lifecycle.Module).%New(module)
    set module.Lifecycle.PhaseList = $listbuild("Reload", "Compile", "Test", "Package", "Verify")

    set verifyScoped = ##class(%IPM.Storage.ResourceReference).%New()
    set verifyScoped.Scope = "verify"
    set verifyScoped.Module = module
    do $$$AssertEquals(verifyScoped.IsInScope("Reload"), 0, "Scope=verify is out of scope in Reload")
    do $$$AssertEquals(verifyScoped.IsInScope("Compile"), 0, "Scope=verify is out of scope in Compile")
    do $$$AssertEquals(verifyScoped.IsInScope("Verify"), 1, "Scope=verify is in scope in Verify")

    set testScoped = ##class(%IPM.Storage.ResourceReference).%New()
    set testScoped.Scope = "test"
    set testScoped.Module = module
    do $$$AssertEquals(testScoped.IsInScope("Reload"), 1, "Scope=test is in scope in Reload when the phases include Test")
}

Method TestShouldMap()
{
    set module = ##class(%IPM.Storage.Module).%New()
    set module.Mode = "build"
    do $$$AssertEquals(##class(%IPM.General.Mode).ShouldMap(module, .params), 1, "build maps")
    set module.Mode = "dev"
    do $$$AssertEquals(##class(%IPM.General.Mode).ShouldMap(module, .params), 0, "dev does not map")
    set module.Mode = "prod"
    do $$$AssertEquals(##class(%IPM.General.Mode).ShouldMap(module, .params), 0, "prod does not map")

    set params("Map") = 1
    do $$$AssertEquals(##class(%IPM.General.Mode).ShouldMap(module, .params), 1, "prod with -map maps")
    set params("NoMapping") = 1
    do $$$AssertEquals(##class(%IPM.General.Mode).ShouldMap(module, .params), 0, "NoMapping wins over -map")

    kill params
    set params("NoMapping") = 1
    set module.Mode = "build"
    do $$$AssertEquals(##class(%IPM.General.Mode).ShouldMap(module, .params), 0, "build with NoMapping does not map")
}

/// The manifest parse rejects an invalid Mode on a resource or Invoke. ValidateUnitTestModes() rejects any Mode on a unit test.
Method TestManifestModes()
{
    set module = ..ModuleFromManifest("<Resource Name=""X.A.CLS"" Mode=""Dev, BUILD""/><Invoke Class=""X.A"" Method=""Run"" Mode=""prod""/><UnitTest Name=""/tests/"" Package=""X.Tests"" Phase=""test""/>")
    try {
        do module.ValidateUnitTestModes()
        set thrown = 0
    } catch ex {
        set thrown = 1
    }
    do $$$AssertNotTrue(thrown, "Valid modes and a UnitTest without a Mode pass")

    do ..AssertManifestThrows("<Resource Name=""X.A.CLS"" Mode=""dev,staging""/>", "with value dev,staging for element Resource")
    do ..AssertManifestThrows("<Invoke Class=""X.A"" Method=""Run"" Mode=""deploy""/>", "with value deploy for element Invoke")
    do ..AssertManifestThrows("<UnitTest Name=""/tests/"" Package=""X.Tests"" Phase=""test"" Mode=""prod""/>", "in module 'mode-test' cannot have a Mode.")
}

/// Returns module mode-test with <var>items</var> as its manifest's contents, transformed as a load transforms them.
Method ModuleFromManifest(items As %String) As %IPM.Storage.Module [ Private ]
{
    set stream = ##class(%Stream.GlobalCharacter).%New()
    do stream.Write("<?xml version=""1.0""?><Export generator=""IRIS"" version=""26""><Document name=""mode-test.ZPM""><Module><Name>mode-test</Name><Version>1.0.0</Version>" _ items _ "</Module></Document></Export>")
    set module = ##class(%IPM.Utils.Module).GetModuleObjectFromStream(##class(%IPM.StudioDocument.Module).TransformManifest(stream), .found)
    do $$$AssertTrue(found, "Manifest has a module")
    return module
}

Method AssertManifestThrows(items As %String, expectedText As %String) [ Private ]
{
    set thrown = 0
    try {
        do ..ModuleFromManifest(items).ValidateUnitTestModes()
    } catch ex {
        set thrown = 1
        set text = $system.Status.GetErrorText(ex.AsStatus())
        do $$$AssertTrue(text [ expectedText, "Expected '" _ expectedText _ "' in: " _ text)
    }
    do $$$AssertTrue(thrown, "Expected a throw for " _ items)
}

}
