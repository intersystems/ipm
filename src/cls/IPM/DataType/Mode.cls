/// A module's install mode, as <class>%IPM.Storage.Module</class> stores it.
Class %IPM.DataType.Mode Extends %String [ ClassType = datatype ]
{

Parameter MAXLEN = 5;

Parameter VALUELIST = ",dev,build,prod";

/// Returns every mode as a $list.
ClassMethod GetModes() As %List
{
    return $listfromstring($extract(..#VALUELIST, 2, *))
}

}
