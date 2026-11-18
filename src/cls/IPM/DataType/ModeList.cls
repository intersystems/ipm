Class %IPM.DataType.ModeList Extends %String [ ClassType = datatype ]
{

Parameter MAXLEN = 50;

ClassMethod IsValid(%val As %RawString) As %Status
{
    if %val = "" {
        return $$$OK
    }
    set modeList = $listfromstring(##class(%IPM.DataType.ModeList).Normalize(%val))
    set pointer = 0
    while $listnext(modeList, pointer, mode) {
        if '##class(%IPM.General.Mode).IsValid(mode) {
            return $$$ERROR($$$DatatypeValidationFailed, ##safeexpression(""""_$get(%classname,"???")_":"_$get(%membername,"???")_""""), %val)
        }
    }
    return $$$OK
}

ClassMethod Normalize(%val As %RawString) As %String
{
    set modes = ""
    for i=1:1:$length(%val, ",") {
        set modes = modes _ $listbuild($zconvert($zstrip($piece(%val, ",", i), "<>W"), "L"))
    }
    return $listtostring(modes)
}

}
