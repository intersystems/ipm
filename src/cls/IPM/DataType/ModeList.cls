Class %IPM.DataType.ModeList Extends %String [ ClassType = datatype ]
{

Parameter MAXLEN = 50;

ClassMethod IsValid(%val As %RawString) As %Status
{
    if %val = "" {
        quit $$$OK
    }

    // Split on comma and validate each mode
    for i=1:1:$length(%val, ",") {
        set piece = $zstrip($piece(%val, ",", i), "<>W")
        set pieceLower = $zconvert(piece, "L")
        if (pieceLower '= "dev") && (pieceLower '= "build") && (pieceLower '= "prod") {
            return $$$ERROR($$$DatatypeValidationFailed, ##safeexpression(""""_$get(%classname,"???")_":"_$get(%membername,"???")_""""), %val)
        }
    }

    quit $$$OK
}

ClassMethod Normalize(%val As %RawString) As %String
{
    if %val = "" {
        quit ""
    }

    // Split on comma, trim and lowercase each piece, then rejoin
    set result = ""
    for i=1:1:$length(%val, ",") {
        set piece = $zstrip($piece(%val, ",", i), "<>W")
        set pieceLower = $zconvert(piece, "L")
        if result '= "" {
            set result = result _ ","
        }
        set result = result _ pieceLower
    }

    quit result
}

}
