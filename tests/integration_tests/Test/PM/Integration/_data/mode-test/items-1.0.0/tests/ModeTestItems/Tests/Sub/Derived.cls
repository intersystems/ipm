Class ModeTestItems.Tests.Sub.Derived Extends ModeTestItems.Tests.Base
{

Method TestSetsMarker()
{
    do ##class(ModeTestItems.Marker).Set("unittest-subdir-ran")
    do $$$AssertTrue(1)
}

}
