/// Records that an Invoke ran by setting ^IRIS.Temp.ModeTest(<namespace>, <tag>).
Class ModeTestParent.Marker
{

ClassMethod Set(tag As %String)
{
    set ^IRIS.Temp.ModeTest($namespace, tag) = ""
}

}
