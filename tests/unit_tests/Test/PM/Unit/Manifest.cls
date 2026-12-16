Class Test.PM.Unit.Manifest Extends %UnitTest.TestCase
{

/// Transform() replaces an existing SystemRequirements Version with the IRIS version
/// packaging ran on.
Method TestTransformReplacesSystemRequirementsVersion()
{
    set source = ##class(%Stream.TmpCharacter).%New()
    do source.Write("<Export generator=""IRIS"" version=""26""><Document name=""sysreq-check.ZPM""><Module>")
    do source.Write("<Name>sysreq-check</Name><Version>1.0.0</Version><SystemRequirements Version=""2020.1""/>")
    do source.Write("</Module></Document></Export>")
    do source.Rewind()

    set transformed = ##class(%IPM.Utils.Manifest).Transform(source, "2099.1", "abc")
    set result = transformed.Read($$$MaxStringLength)

    do $$$AssertTrue(result [ "<SystemRequirements Version=""2099.1""", "SystemRequirements Version is the packaging IRIS version: " _ result)
    do $$$AssertNotTrue(result [ "2020.1", "Previous SystemRequirements Version is gone")
}

/// Transform() drops a stale Checksum element when there is none to inject.
Method TestTransformDropsStaleChecksum()
{
    set source = ##class(%Stream.TmpCharacter).%New()
    do source.Write("<Module>")
    do source.Write("<Name>stale-checksum</Name><Version>1.0.0</Version>")
    do source.Write("<Packaging>module</Packaging>")
    do source.Write("<Checksum Algorithm=""SHA-256"">abc123</Checksum>")
    do source.Write("</Module>")
    do source.Rewind()

    set transformed = ##class(%IPM.Utils.Manifest).Transform(source, "2099.1")
    set result = transformed.Read($$$MaxStringLength)

    do $$$AssertTrue(result [ "Version=""2099.1""", "SystemRequirements Version is the target version")
    do $$$AssertTrue(result [ "<Packaging>module</Packaging>", "Packaging stays module")
    do $$$AssertNotTrue(result [ "Checksum", "Stale Checksum is gone")
}

}
