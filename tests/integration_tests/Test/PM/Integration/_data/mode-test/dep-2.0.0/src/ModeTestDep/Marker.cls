/// Records that an Invoke ran by setting ^IRIS.Temp.ModeTest(<namespace>, <tag>).
Class ModeTestDep.Marker
{

ClassMethod Set(tag As %String)
{
    set ^IRIS.Temp.ModeTest($namespace, tag) = ""
}

}
