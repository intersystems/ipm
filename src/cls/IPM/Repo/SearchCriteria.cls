Class %IPM.Repo.SearchCriteria Extends (%RegisteredObject, %XML.Adaptor)
{

Parameter NAMESPACE As STRING = "http://www.intersystems.com/PackageManager";

Parameter XMLIGNOREINVALIDTAG = 1;

Parameter XMLIGNOREINVALIDATTRIBUTE = 1;

Property Name As %String;

Property VersionExpression As %String;

Property Registry As %String;

Property IncludePrerelease As %Boolean;

Property IncludeSnapshots As %Boolean;

Property Keywords As list Of %String;

/// Deprecated. Repository searches always return every matching version.
Property AllVersions As %Boolean [ Deprecated ];

/// Filter by packaging type: "source" or "database". Empty means no filter.
Property Packaging As %String(VALUELIST = ",source,database");

Method KeywordsSet(%value) As %Status
{
    if $isobject(%value) {
        set i%Keywords = %value
    } else {
        do ..Keywords.Clear()
        if '$listvalid(%value) {
            set %value = $listfromstring(%value," ")
        }
        set tPointer = 0
        while $listnext(%value,tPointer,tValue) {
            if ($get(tValue) '= "") {
                do ..Keywords.Insert(tValue)
            }
        }
    }
}

}
