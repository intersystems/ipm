Class Test.PM.Unit.Mode Extends %UnitTest.TestCase
{

Method TestModeList()
{
    // Valid values
    set validCases = $listbuild("", "dev", "build,prod", "Dev, BUILD")
    set ptr = 0
    while $listnext(validCases, ptr, value) {
        do $$$AssertStatusOK(##class(%IPM.DataType.ModeList).IsValid(value), value)
    }

    // Invalid values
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
    set buildMatchesDev = ##class(%IPM.General.Mode).Includes("build", "dev")
    do $$$AssertNotTrue(buildMatchesDev)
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
    do $$$AssertTrue(thrown, "Expected Choose to throw")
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
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "build"), $listbuild("Command", "load /x")))
    do ..AssertChooseThrows(installed, .request, "mode-test is installed in dev mode and cannot change to build mode without -force. Use `load /x -build -force`, or `uninstall mode-test` first.")

    // the same with Force=1
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "build"), $listbuild("Force", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "build")

    // installed build, Mode="build"
    set installed = {"Name":"mode-test","Mode":"build"}
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "build")))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "build")

    // Mode="bogus"
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "bogus")))
    do ..AssertChooseThrows("", .request, "Invalid mode 'bogus'. Use dev, build, or prod.")

    // Mode="dev,build"
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "dev,build")))
    do ..AssertChooseThrows("", .request, "Invalid mode 'dev,build'. Use dev, build, or prod.")
}

Method TestChooseGuard()
{
    set installed = {"Name":"mode-test","Mode":"dev"}

    // no request
    do ..BuildRequest(.request, $listbuild($listbuild("FromRepository", 1), $listbuild("Command", "install mode-test")))
    do ..AssertChooseThrows(installed, .request, "mode-test is installed in dev mode and cannot be replaced from a repository without -force. Use `install mode-test -prod -force` to replace it with a release.")

    // Mode="prod"
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "prod"), $listbuild("FromRepository", 1), $listbuild("Command", "install mode-test")))
    do ..AssertChooseThrows(installed, .request, "mode-test is installed in dev mode and cannot be replaced from a repository without -force. Use `install mode-test -prod -force` to replace it with a release.")

    // Mode="prod", Force=1
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "prod"), $listbuild("Force", 1), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "prod")

    // Mode="dev", WorkingCopy=1
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "dev"), $listbuild("WorkingCopy", 1), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "dev")

    // Mode="dev", WorkingCopy=0
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "dev"), $listbuild("WorkingCopy", 0), $listbuild("FromRepository", 1), $listbuild("Command", "install mode-test")))
    do ..AssertChooseThrows(installed, .request, "mode-test is installed in dev mode and cannot be replaced from a repository without -force. Use `install mode-test -prod -force` to replace it with a release.")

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
    do ..BuildRequest(.request, $listbuild($listbuild("Mode", "dev"), $listbuild("FromRepository", 1), $listbuild("WorkingCopy", 1), $listbuild("ReadOnly", 1), $listbuild("Repository", "ro")))
    do ..AssertChooseThrows(installed, .request, "mode-test cannot be installed in dev mode from read-only repository ro.")

    // nothing installed, the name comes from the request
    do ..BuildRequest(.request, $listbuild($listbuild("Name", "mode-test"), $listbuild("Mode", "dev"), $listbuild("FromRepository", 1), $listbuild("WorkingCopy", 1), $listbuild("ReadOnly", 1), $listbuild("Repository", "ro")))
    do ..AssertChooseThrows("", .request, "mode-test cannot be installed in dev mode from read-only repository ro.")

    // a remote read-only repository, WorkingCopy=0
    do ..BuildRequest(.request, $listbuild($listbuild("Name", "mode-test"), $listbuild("Mode", "dev"), $listbuild("FromRepository", 1), $listbuild("WorkingCopy", 0), $listbuild("ReadOnly", 1), $listbuild("Repository", "ro")))
    do ..AssertChooseThrows("", .request, "mode-test cannot be installed in dev mode from read-only repository ro.")

    // installed dev, no request, Force=1, ReadOnly=1
    set installed = {"Name":"mode-test","Mode":"dev"}
    do ..BuildRequest(.request, $listbuild($listbuild("Force", 1), $listbuild("ReadOnly", 1)))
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

    // fresh under dev with WorkingCopy=1, Snapshot=1
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "dev"), $listbuild("WorkingCopy", 1), $listbuild("Snapshot", 1), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose("", .request), "dev")

    // the same with ReadOnly=1
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "dev"), $listbuild("WorkingCopy", 1), $listbuild("Snapshot", 1), $listbuild("ReadOnly", 1), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose("", .request), "prod")

    // installed prod under build
    set installed = {"Name":"mode-test","Mode":"prod"}
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "build"), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "prod")

    // installed dev, Upgrade=1
    set installed = {"Name":"mode-test","Mode":"dev"}
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "build"), $listbuild("Upgrade", 1), $listbuild("FromRepository", 1)))
    do ..AssertChooseThrows(installed, .request, "Dependency mode-test is installed in dev mode and cannot be upgraded from a repository. Load the newer version from its working copy first, or use -force.")

    // the same with Force=1
    do ..BuildRequest(.request, $listbuild($listbuild("ParentMode", "build"), $listbuild("Upgrade", 1), $listbuild("Force", 1), $listbuild("FromRepository", 1)))
    do $$$AssertEquals(##class(%IPM.General.Mode).Choose(installed, .request), "dev")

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
    do $$$AssertNotTrue(##class(%IPM.General.Mode).IsUpgrade(installed, "1.0.0+snapshot", 1), "The same snapshot from a working copy")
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

}
