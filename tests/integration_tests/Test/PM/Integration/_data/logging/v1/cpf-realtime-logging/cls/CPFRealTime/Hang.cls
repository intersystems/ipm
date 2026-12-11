/// Fixture for Test.PM.Integration.Logging:TestCPFMergeLogsInRealTime
Class CPFRealTime.Hang
{

/// Run by the Execute action of hang.cpf. Writes a line and then hangs for 1.5 seconds before the merge completes.
ClassMethod Run() As %Status
{
    hang 1.5
    return $$$OK
}

}
