/// Invoke targets that set markers in ^InvokeTest. "order" lists the Configure and Activate
/// invokes in the order they ran.
Class InvokeModule.Setup
{

/// Compile.After: sets the "compile" marker.
ClassMethod OnCompile() As %Status
{
    set ^InvokeTest("compile") = 1
    quit $$$OK
}

/// Configure.After: counts runs in "configure" and appends "configure" to "order".
ClassMethod OnConfigure() As %Status
{
    set ^InvokeTest("configure") = $get(^InvokeTest("configure")) + 1
    set ^InvokeTest("order") = $get(^InvokeTest("order")) _ $listbuild("configure")
    quit $$$OK
}

/// Activate.After: sets the "activate" marker and appends "activate" to "order".
ClassMethod OnActivate() As %Status
{
    set ^InvokeTest("activate") = 1
    set ^InvokeTest("order") = $get(^InvokeTest("order")) _ $listbuild("activate")
    quit $$$OK
}

/// Unconfigure.After: counts runs in "unconfigure".
ClassMethod OnUnconfigure() As %Status
{
    set ^InvokeTest("unconfigure") = $get(^InvokeTest("unconfigure")) + 1
    quit $$$OK
}

}
