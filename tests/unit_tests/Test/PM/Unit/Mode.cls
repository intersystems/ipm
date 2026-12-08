Class Test.PM.Unit.Mode Extends %UnitTest.TestCase
{

Method TestModeList()
{
    set validCases = $listbuild("", "dev", "build,prod", "Dev, BUILD")
    set ptr = 0
    while $listnext(validCases, ptr, value) {
        do $$$AssertStatusOK(##class(%IPM.DataType.ModeList).IsValid(value), value)
    }

    set invalidCases = $listbuild("test", "dev,deploy", "dev,", ",dev")
    set ptr = 0
    while $listnext(invalidCases, ptr, value) {
        do $$$AssertStatusNotOK(##class(%IPM.DataType.ModeList).IsValid(value), value)
    }

    set text = $system.Status.GetErrorText(##class(%IPM.DataType.ModeList).IsValid("dev,deploy"))
    do $$$AssertTrue(text [ "deploy", text)
    do $$$AssertEquals(##class(%IPM.DataType.ModeList).Normalize(" Dev , BUILD "), "dev,build")
}

Method TestIncludes()
{
    do $$$AssertTrue(##class(%IPM.General.Mode).Includes("", "dev"))
    do $$$AssertTrue(##class(%IPM.General.Mode).Includes("dev,build", "build"))
    do $$$AssertTrue(##class(%IPM.General.Mode).Includes("Dev, BUILD", "build"))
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

Method BuildRequest(ByRef request, values As %List) [ Private ]
{
    kill request
    if values '= "" {
        set ptr = 0
        while $listnext(values, ptr, pair) {
            set $listbuild(key, value) = pair
            set request(key) = value
        }
    }
}

Method AssertChooseThrows(installed, ByRef request, expectedText As %String) [ Private ]
{
    set thrown = 0
    try {
        set result = ##class(%IPM.General.Mode).Choose(installed, .request)
    } catch ex {
        set thrown = 1
        set message = ex.AsStatus()
        set text = $system.Status.GetErrorText(message)
        do $$$AssertTrue(text [ expectedText, "Expected '" _ expectedText _ "' in: " _ text)
    }
    do $$$AssertTrue(thrown, "Expected %IPM.General.Mode:Choose() to throw")
}

Method TestChooseTopLevel()
{
    // fresh, no request
    kill request
    do ..BuildRequest(.request, "")
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose("", .request), "prod")

    // fresh, Mode="BUILD"
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "BUILD")))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose("", .request), "build")

    // installed build, no request
    set installed = {"Name":"mode-test","Mode":"build"}
    kill request
    do ..BuildRequest(.request, "")
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "build")

    // installed with Mode="", no request
    set installed = {"Name":"mode-test","Mode":""}
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "prod")

    // installed dev, Mode="build"
    set installed = {"Name":"mode-test","Mode":"dev"}
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "build")))
    do ..AssertChooseThrows(installed, .request, "mode-test is installed in dev mode. Run the command again with -force to change it to build mode and keep what dev mode installed, or uninstall mode-test first for a clean switch.")

    // the same with Force=1
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "build"), $listbuild("Force", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "build")

    // installed build, Mode="build"
    set installed = {"Name":"mode-test","Mode":"build"}
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "build")))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "build")

    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "bogus")))
    do ..AssertChooseThrows("", .request, "Invalid mode 'bogus'. Use dev, build, or prod.")

    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "dev,build")))
    do ..AssertChooseThrows("", .request, "Invalid mode 'dev,build'. Use dev, build, or prod.")
}

Method TestChooseGuard()
{
    set installed = {"Name":"mode-test","Mode":"dev"}

    // no request
    do ..BuildRequest(.request, $listbuild($listbuild("FromRepository", 1)))
    do ..AssertChooseThrows(installed, .request, "mode-test is installed in dev mode, and installing it from a repository replaces its working copy. Run the command again with -dev to stay in dev mode, with -force to switch to prod mode and keep what dev mode installed, or uninstall mode-test first for a clean install.")

    // Mode="prod"
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "prod"), $listbuild("FromRepository", 1)))
    do ..AssertChooseThrows(installed, .request, "mode-test is installed in dev mode, and installing it from a repository replaces its working copy. Run the command again with -dev to stay in dev mode, with -force to switch to prod mode and keep what dev mode installed, or uninstall mode-test first for a clean install.")

    // Mode="build" names build as the mode -force switches to
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "build"), $listbuild("FromRepository", 1)))
    do ..AssertChooseThrows(installed, .request, "with -force to switch to build mode")

    // Mode="prod", Force=1
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "prod"), $listbuild("Force", 1), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "prod")

    // Force=1 alone switches to prod
    do ..BuildRequest(.request, $listbuild($listbuild("Force", 1), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "prod")

    // Mode="dev"
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "dev"), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "dev")

    // PermitDowngrade=1
    do ..BuildRequest(.request, $listbuild($listbuild("PermitDowngrade", 1), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "dev")

    // module named zpm
    set installed = {"Name":"zpm","Mode":"dev"}
    do ..BuildRequest(.request, $listbuild($listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "dev")

    // FromRepository=0
    set installed = {"Name":"mode-test","Mode":"dev"}
    do ..BuildRequest(.request, $listbuild($listbuild("FromRepository", 0)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "dev")
}

Method TestChooseReadOnly()
{

    // fresh, Mode="dev", ReadOnly=1
    set installed = {"Name":"mode-test"}
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "dev"), $listbuild("FromRepository", 1), $listbuild("InPlace", 1), $listbuild("ReadOnly", 1), $listbuild("Repository", "ro")))
    do ..AssertChooseThrows(installed, .request, "Repository ro is read-only, so mode-test cannot be installed from it in dev mode. Run the command again with -prod or -build, or load mode-test from its working copy with -dev.")

    // nothing installed, the name comes from the request
    do ..BuildRequest(.request, $listbuild($listbuild("Name", "mode-test"), $listbuild("Mode", "dev"), $listbuild("FromRepository", 1), $listbuild("InPlace", 1), $listbuild("ReadOnly", 1), $listbuild("Repository", "ro")))
    do ..AssertChooseThrows("", .request, "Repository ro is read-only, so mode-test cannot be installed from it in dev mode. Run the command again with -prod or -build, or load mode-test from its working copy with -dev.")

    // a remote read-only repository, InPlace=0
    do ..BuildRequest(.request, $listbuild($listbuild("Name", "mode-test"), $listbuild("Mode", "dev"), $listbuild("FromRepository", 1), $listbuild("InPlace", 0), $listbuild("ReadOnly", 1), $listbuild("Repository", "ro")))
    do ..AssertChooseThrows("", .request, "Repository ro is read-only, so mode-test cannot be installed from it in dev mode. Run the command again with -prod or -build, or load mode-test from its working copy with -dev.")

    // installed dev, no request, PermitDowngrade=1, ReadOnly=1: only a requested dev mode is checked
    set installed = {"Name":"mode-test","Mode":"dev"}
    do ..BuildRequest(.request, $listbuild($listbuild("PermitDowngrade", 1), $listbuild("FromRepository", 1), $listbuild("ReadOnly", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "dev")
}

Method TestChooseDependency()
{

    // fresh under build
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "build"), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose("", .request), "build")

    // fresh under prod
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "prod"), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose("", .request), "prod")

    // fresh under dev
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "dev"), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose("", .request), "prod")

    // fresh under dev with InPlace=1, Snapshot=1
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "dev"), $listbuild("InPlace", 1), $listbuild("Snapshot", 1), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose("", .request), "dev")

    // the same with ReadOnly=1
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "dev"), $listbuild("InPlace", 1), $listbuild("Snapshot", 1), $listbuild("ReadOnly", 1), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose("", .request), "prod")

    // installed prod under build
    set installed = {"Name":"mode-test","Mode":"prod"}
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "build"), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "prod")

    // installed dev, Upgrade=1
    set installed = {"Name":"mode-test","Mode":"dev"}
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "build"), $listbuild("Upgrade", 1), $listbuild("FromRepository", 1)))
    do ..AssertChooseThrows(installed, .request, "Dependency mode-test is installed in dev mode, so it cannot be upgraded. Load the newer version from mode-test's working copy first, or uninstall mode-test.")

    // the same with Force=1, which applies only to the module named on the command
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "build"), $listbuild("Upgrade", 1), $listbuild("Force", 1), $listbuild("FromRepository", 1)))
    do ..AssertChooseThrows(installed, .request, "Dependency mode-test is installed in dev mode, so it cannot be upgraded.")

    // installed dev, Upgrade=0
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "build"), $listbuild("Upgrade", 0), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "dev")

    // Mode="bogus" on a dependency request is ignored
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "bogus"), $listbuild("ParentMode", "build"), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose("", .request), "build")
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
