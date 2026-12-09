Class ModeTestItems.Tests.Sample Extends %UnitTest.TestCase
{

Method TestSetsMarker()
{
    do ##class(ModeTestItems.Marker).Set("unittest-ran")
    do $$$AssertTrue(1)
}

}
