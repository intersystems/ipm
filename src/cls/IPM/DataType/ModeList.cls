/// Comma-separated list of modes, stored lowercase with no spaces, such as "dev,build". Empty means every mode.
Class %IPM.DataType.ModeList Extends %String [ ClassType = datatype ]
{

Parameter MAXLEN = 50;

ClassMethod IsValid(%val As %RawString) As %Status
{
    if %val = "" {
        return $$$OK
    }
    set modeList = $listfromstring(%val)
    set pointer = 0
    while $listnext(modeList, pointer, mode) {
        if $$$ISERR(##class(%IPM.DataType.Mode).IsValid(mode)) {
            return $$$ERROR($$$DatatypeValidationFailed, ##safeexpression(""""_$get(%classname,"???")_":"_$get(%membername,"???")_""""), %val)
        }
    }
    return $$$OK
}

/// Lowercases each mode and strips the spaces around it, so module.xml may write Mode="Dev, Build".
ClassMethod XSDToLogical(%val As %String) As %String
{
    set modes = ""
    for i=1:1:$length(%val, ",") {
        set modes = modes _ $listbuild($zconvert($zstrip($piece(%val, ",", i), "<>W"), "L"))
    }
    return $listtostring(modes)
}

}
