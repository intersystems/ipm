/// Sets markers in ^InvokeTest when the root's InstallerClass callbacks run.
Class InvokeModule.Installer
{

ClassMethod OnInstallComponent(
	pDatabase As %String,
	pVerbose As %Boolean,
	pDevMode As %Boolean,
	pIsUpgrade As %Boolean) As %Status
{
    set ^InvokeTest("oninstall") = $get(^InvokeTest("oninstall")) + 1
    quit $$$OK
}

/// Also records the InstallDir it was given.
ClassMethod OnConfigureComponent(
	pNamespace As %String,
	pVerbose As %Boolean,
	ByRef pVars) As %Status
{
    set ^InvokeTest("onconfigure") = $get(^InvokeTest("onconfigure")) + 1
    set ^InvokeTest("installdir") = $get(pVars("InstallDir"))
    quit $$$OK
}

ClassMethod OnUnconfigureComponent(
	pNamespace As %String,
	pVerbose As %Boolean,
	pPurge As %Boolean,
	ByRef pVars) As %Status
{
    set ^InvokeTest("onunconfigure") = $get(^InvokeTest("onunconfigure")) + 1
    quit $$$OK
}

ClassMethod OnUnInstallComponent(
	pDatabase As %String,
	pVerbose As %Boolean) As %Status
{
    set ^InvokeTest("onuninstall") = $get(^InvokeTest("onuninstall")) + 1
    quit $$$OK
}

}
