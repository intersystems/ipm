/// Fixture for Test.PM.Integration.Logging:TestNestedShellFinalize
Class NestedShell.ClassToInvoke
{

/// Runs a nested ShellInternal() call and then writes a marker line to the log, which is lost if the nested call closed the log.
ClassMethod RunNestedShell() [ Internal ]
{
    do ##class(%IPM.Main).ShellInternal("repo -list", .exception)
    if $isobject(exception) {
        throw exception
    }
    $$$ThrowOnError(##class(%IPM.General.LogManager).%Get().WriteLogLine("Written after nested ShellInternal",,1))
}

}
