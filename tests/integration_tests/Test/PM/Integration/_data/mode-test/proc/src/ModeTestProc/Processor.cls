/// Records the DeveloperMode parameter it sees at Reload by setting ^IRIS.Temp.ModeTest(<namespace>, "processor-devmode-<value>").
Class ModeTestProc.Processor Extends %IPM.ResourceProcessor.Abstract
{

Method OnPhase(
	pPhase As %String,
	ByRef pParams,
	Output pResourceHandled As %Boolean = 0) As %Status
{
    if pPhase = "Reload" {
        set ^IRIS.Temp.ModeTest($namespace, "processor-devmode-" _ $get(pParams("DeveloperMode"))) = ""
    }
    quit $$$OK
}

}
