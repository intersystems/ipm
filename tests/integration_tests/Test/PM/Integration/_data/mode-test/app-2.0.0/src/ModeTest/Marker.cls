/// Records that an Invoke ran by setting ^IRIS.Temp.ModeTest(<namespace>, <tag>).
Class ModeTest.Marker
{

ClassMethod Set(tag As %String)
{
    set ^IRIS.Temp.ModeTest($namespace, tag) = ""
}

ClassMethod Fail()
{
    throw ##class(%Exception.General).%New("FailPhase", 5001, , "FailPhase invoke failed")
}

}
