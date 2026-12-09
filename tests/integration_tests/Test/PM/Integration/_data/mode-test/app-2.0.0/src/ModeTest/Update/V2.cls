Class ModeTest.Update.V2 Extends %IPM.General.Update.VersionBase
{

ClassMethod GetOrderedMethodsPrimaryOnly() As %Library.DynamicArray
{
    return []
}

ClassMethod GetOrderedMethods() As %Library.DynamicArray
{
    return ["SetUpdateStep"]
}

ClassMethod SetUpdateStep()
{
    do ##class(ModeTest.Marker).Set("update-step")
}

}
