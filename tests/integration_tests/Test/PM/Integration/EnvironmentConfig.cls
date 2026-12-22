Class Test.PM.Integration.EnvironmentConfig Extends Test.PM.Integration.Base
{

Method TestInstallTimeConfig()
{
    set TargetPath = "install-time-config"
    set localRepoPath = ..GetModuleDir(TargetPath)
    set packageName = "install-time-config"
    set envPath1 = ##class(%File).Construct($get(^UnitTestRoot), "_data", TargetPath, "env1.json")
    set envPath2 = ##class(%File).Construct($get(^UnitTestRoot), "_data", TargetPath, "env2.json")

    set tSC = ##class(%IPM.Main).Shell("repo -fs -name local -path " _ localRepoPath)
    do $$$AssertStatusOK(tSC, "Set up local repo successfully")

    do ##class(%IPM.Utils.Module).BeginCaptureOutput(.cookie)
    // If the env.json files is not properly read, the RunOnLoad() method generator in the package will throw an error, causing a `Compile` failure
    set tSC = ##class(%IPM.Main).Shell($$$FormatText("install %1 -verbose -env %2;%3", packageName, envPath1, envPath2))
    do ##class(%IPM.Utils.Module).EndCaptureOutput(cookie, .output)
    do $$$AssertStatusOK(tSC, "Installed module with its dependency successfully")
    do $$$AssertTrue(..FindStringInMultiDimArray("Successfully acquired magic value: 1234", .output))
    do $$$AssertTrue(..FindStringInMultiDimArray("Successfully acquired magic value: 42", .output))

    set tSC = ##class(%IPM.Main).Shell("repo -delete-all")
    do $$$AssertStatusOK(tSC, "Deleted all repos successfully")
}

Method TestPhaseConfig()
{
    set TargetPath = "phase-config"
    set packagePath = ..GetModuleDir(TargetPath, "package")
    set envPath = ##class(%File).Construct($get(^UnitTestRoot), "_data", TargetPath, "env.json")
    set packageName = "phase-config"

    do ##class(%IPM.Utils.Module).BeginCaptureOutput(.cookie)
    set tSC = ##class(%IPM.Main).Shell($$$FormatText("load %1 -env %2", packagePath, envPath))
    do ##class(%IPM.Utils.Module).EndCaptureOutput(cookie, .output)
    do $$$AssertStatusOK(tSC, "Loaded module successfully")
    do $$$AssertTrue(..FindStringInMultiDimArray("AfterCompile: xxx", .output))

    for template = "verify %1 -only -env %2", "%1 verify -only -env %2" {
        do ##class(%IPM.Utils.Module).BeginCaptureOutput(.cookie)
        set tSC = ##class(%IPM.Main).Shell($$$FormatText(template, packageName, envPath))
        do ##class(%IPM.Utils.Module).EndCaptureOutput(cookie, .output)
        do $$$AssertStatusOK(tSC, "Verified module successfully")
        do $$$AssertTrue(..FindStringInMultiDimArray("BeforeVerify: yyy", .output))
    }

    do ##class(%IPM.Utils.Module).BeginCaptureOutput(.cookie)
    set tSC = ##class(%IPM.Main).Shell($$$FormatText("%1 CustomPhase -env %2", packageName, envPath))
    do ##class(%IPM.Utils.Module).EndCaptureOutput(cookie, .output)
    do $$$AssertStatusOK(tSC, "Ran custom phase ""MyPhase"" successfully")
    do $$$AssertTrue(..FindStringInMultiDimArray("MyPhase: zzz", .output))
}

}
