/// Tests that RunCommandandStreamToLog, and PipInstall which uses it, log the output of a command while it is running
Class Test.PM.Unit.RunCommandAndStreamToLog Extends %UnitTest.TestCase
{

/// Runs a shell snippet through RunCommandAndStreamToLog and returns its exit code.
/// The snippet runs in /bin/sh on Unix and in cmd.exe on Windows, so it only uses syntax that both accept.
/// @Argument snippet	Script to run.
/// @Argument outputStream	Stream that receives the lines of output.
/// @Argument mergeStderr	Whether stderr is included in the output.
ClassMethod RunSnippet(
	snippet As %String,
	outputStream As %Stream.TmpCharacter,
	mergeStderr As %Boolean = 0) As %Integer [ Internal ]
{
    if $$$isWINDOWS {
        set command = $listbuild("cmd.exe", "/C", snippet)
    } else {
        set command = $listbuild("/bin/sh", "-c", snippet)
    }
    return ##class(%IPM.Utils.Module).RunCommandAndStreamToLog(command, outputStream, , , mergeStderr)
}

/// Tests that stdout lines are captured as written and the exit code is returned
Method TestStdoutLinesAndExitCode()
{
    set outputStream = ##class(%Stream.TmpCharacter).%New()
    set exitCode = ..RunSnippet("echo first && echo second && exit 3", outputStream)
    do $$$AssertEquals(exitCode, 3, "Exit code is returned")
    do outputStream.Rewind()
    do $$$AssertEquals(outputStream.ReadLine(), "first", "First line is captured")
    do $$$AssertEquals(outputStream.ReadLine(), "second", "Second line is captured")
    do $$$AssertTrue(outputStream.AtEnd, "No other lines are captured")
}

/// Tests that stderr is included in the output when it is merged, arguments with spaces are kept whole, and the exit code is returned
Method TestStderrMerged()
{
    set outputStream = ##class(%Stream.TmpCharacter).%New()
    set exitCode = ..RunSnippet("echo out put && echo err or 1>&2 && exit 3", outputStream, 1)
    do $$$AssertEquals(exitCode, 3, "Exit code is returned")
    do outputStream.Rewind()
    set text = outputStream.Read(1000)
    do $$$AssertTrue(text [ "out put", "stdout is captured with the space kept")
    do $$$AssertTrue(text [ "err or", "stderr is captured when merged")
}

/// Tests that PipInstall logs each line of pip output while pip is still running.
/// A fake pip prints a line, pauses for 2 seconds, and prints another line. The lines are only logged
/// about 2 seconds apart if the first is logged before the fake pip exits.
Method TestPipInstallLogsInRealTime()
{
    set workDir = ##class(%File).NormalizeDirectory("pip-realtime-test", $$$FileTempDir)
    do ##class(%File).RemoveDirectoryTree(workDir)
    $$$ThrowOnError(##class(%File).CreateDirectoryChain(workDir))

    set pipCallerKey = ##class(%IPM.Repo.UniversalSettings).#PipCaller
    set standaloneKey = ##class(%IPM.Repo.UniversalSettings).#UseStandalonePip
    set oldPipCaller = ##class(%IPM.Repo.UniversalSettings).GetValue(pipCallerKey)
    set oldStandalone = ##class(%IPM.Repo.UniversalSettings).GetValue(standaloneKey)
    set exception = ""
    try {
        $$$ThrowOnError(##class(%IPM.Repo.UniversalSettings).SetValue(pipCallerKey, ..WriteFakePipExecutableScript(workDir)))
        $$$ThrowOnError(##class(%IPM.Repo.UniversalSettings).SetValue(standaloneKey, 1))
        // The log manager singleton does not hold a reference, so logMgr must stay in scope for the log to be written
        set logMgr = ..InitializeLog(workDir)

        $$$ThrowOnError(##class(%IPM.Utils.Module).PipInstall($listbuild("install", "example"), workDir _ "target", 1, 0, , .params))

        set txtLogFile = logMgr.TxtFilePath
        set firstTime = ##class(%IPM.Test.Utils).GetLogTimestamp(txtLogFile, "Collecting first-package")
        set secondTime = ##class(%IPM.Test.Utils).GetLogTimestamp(txtLogFile, "Installing second-package")
        do $$$AssertNotEquals(firstTime, "", "Line printed to stdout is in the log")
        do $$$AssertNotEquals(secondTime, "", "Line printed to stderr is in the log")
        do $$$AssertTrue(##class(%IPM.Test.Utils).SecondsBetween(firstTime, secondTime) >= 1.5, "First line is logged before pip exits")
    } catch ex {
        set exception = ex
    }
    do ##class(%IPM.Repo.UniversalSettings).SetValue(pipCallerKey, oldPipCaller)
    do ##class(%IPM.Repo.UniversalSettings).SetValue(standaloneKey, oldStandalone)
    do ##class(Test.PM.Unit.Logging).KillLogManagerSingleton()
    do ##class(%File).RemoveDirectoryTree(workDir)
    if $isobject(exception) {
        throw exception
    }
}

/// Writes an executable script into directory that stands in for pip. It prints a line to stdout,
/// waits 2 seconds, then prints a line to stderr. The script is a shell script on Unix and a batch file on Windows.
/// Returns the path of the script.
/// @Argument directory	Directory to write the script to.
ClassMethod WriteFakePipExecutableScript(directory As %String) As %String [ Internal ]
{
    set script = ##class(%Stream.FileCharacter).%New()
    if $$$isWINDOWS {
        set path = directory _ "fake-pip.bat"
        set script.Filename = path
        set script.LineTerminator = $char(13, 10)
        $$$ThrowOnError(script.WriteLine("@echo off"))
        $$$ThrowOnError(script.WriteLine("echo Collecting first-package"))
        // ping sends one request per second, so 3 requests take 2 seconds. timeout fails when stdin is redirected.
        $$$ThrowOnError(script.WriteLine("ping -n 3 127.0.0.1 >nul"))
        $$$ThrowOnError(script.WriteLine("echo Installing second-package 1>&2"))
        $$$ThrowOnError(script.%Save())
        return path
    }
    set path = directory _ "fake-pip.sh"
    set script.Filename = path
    set script.LineTerminator = $char(10)
    $$$ThrowOnError(script.WriteLine("#!/bin/sh"))
    $$$ThrowOnError(script.WriteLine("echo 'Collecting first-package'"))
    $$$ThrowOnError(script.WriteLine("sleep 2"))
    $$$ThrowOnError(script.WriteLine("echo 'Installing second-package' 1>&2"))
    $$$ThrowOnError(script.%Save())
    if $zf(-100, "", "chmod", "+x", path) '= 0 {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Unable to make executable: " _ path))
    }
    return path
}

/// Initializes the log manager to write log files into directory and returns it.
/// The caller must keep the returned reference for as long as it logs, because the singleton lookup does not hold one.
/// @Argument directory	Directory to write the log files to.
ClassMethod InitializeLog(directory As %String) As %IPM.General.LogManager [ Internal ]
{
    do ##class(Test.PM.Unit.Logging).KillLogManagerSingleton()
    set logMgr = ##class(%IPM.General.LogManager).%Get()
    set commandInfo = "install"
    set commandInfo("logMgr") = logMgr
    set commandInfo("data", "LogFileDir") = directory
    $$$ThrowOnError(logMgr.InitializeLog("install pip-realtime-test", .commandInfo))
    return logMgr
}

}
