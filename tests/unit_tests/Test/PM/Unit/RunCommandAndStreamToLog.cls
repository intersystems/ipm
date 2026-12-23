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
	ByRef outputStream As %Stream.TmpCharacter,
	mergeStderr As %Boolean = 0) As %Integer [ Internal ]
{
    if $$$isWINDOWS {
        set command = $listbuild("cmd.exe", "/C", snippet)
    } else {
        set command = $listbuild("/bin/sh", "-c", snippet)
    }
    return ##class(%IPM.Utils.Module).RunCommandAndStreamToLog(command, .outputStream, , , mergeStderr)
}

/// Tests that stdout lines are captured as written and the exit code is returned
Method TestStdoutLinesAndExitCode()
{
    set outputStream = ##class(%Stream.TmpCharacter).%New()
    set exitCode = ..RunSnippet("echo first && echo second && exit 3", .outputStream)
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
    set exitCode = ..RunSnippet("echo out put && echo err or 1>&2 && exit 3", .outputStream, 1)
    do $$$AssertEquals(exitCode, 3, "Exit code is returned")
    do outputStream.Rewind()
    set text = outputStream.Read(1000)
    do $$$AssertTrue(text [ "out put", "stdout is captured with the space kept")
    do $$$AssertTrue(text [ "err or", "stderr is captured when merged")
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
