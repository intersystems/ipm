/// Records that an Invoke or test ran by setting ^IRIS.Temp.ModeTest(<namespace>, <tag>).
Class ModeTestNested.Marker
{

ClassMethod Set(tag As %String)
{
    set ^IRIS.Temp.ModeTest($namespace, tag) = ""
}

}
