Class Test.PM.Unit.ResourceProcessor.WebApplication Extends %UnitTest.TestCase
{

Method TestUnknownAttributeWarnsAtValidate()
{
    set processor = ..NewProcessor({"Url": "/my-app", "Directory": "/opt/my-app/"})
    set output = ..Validate(processor, .sc)
    do $$$AssertStatusOK(sc)
    do $$$AssertTrue(output [ "WARNING", output)
    do $$$AssertTrue(output [ ": Directory", output)
}

Method TestKnownAttributesDoNotWarn()
{
    set processor = ..NewProcessor({"Url": "/my-app", "Path": "/opt/my-app/", "Recurse": "1"})
    set output = ..Validate(processor, .sc)
    do $$$AssertStatusOK(sc)
    do $$$AssertNotTrue(output [ "WARNING", output)
}

/// Module.xml import also copies the resource element's own XML attributes into Attributes.
Method TestResourceElementAttributesDoNotWarn()
{
    set processor = ..NewProcessor({"Url": "/my-app", "ProcessorClass": "WebApplication", "Scope": "test", "Preload": "0", "Generated": "1", "Deploy": "1"})
    set output = ..Validate(processor, .sc)
    do $$$AssertStatusOK(sc)
    do $$$AssertNotTrue(output [ "WARNING", output)
}

/// Runs the processor's Validate step and returns what it wrote.
ClassMethod Validate(
	processor As %IPM.ResourceProcessor.WebApplication,
	Output sc As %Status) As %String
{
    do ##class(%IPM.Utils.Module).BeginCaptureOutput(.cookie)
    set sc = processor.OnBeforePhase("Validate")
    do ##class(%IPM.Utils.Module).EndCaptureOutput(cookie, .lines)
    set output = ""
    for i = 1:1:$get(lines) {
        set output = output _ lines(i) _ $char(10)
    }
    return output
}

ClassMethod NewProcessor(attributes As %DynamicObject) As %IPM.ResourceProcessor.WebApplication
{
    set module = ##class(%IPM.Storage.Module).%New()
    set module.Name = "my-app"
    set resource = ##class(%IPM.Storage.ResourceReference).%New()
    set resource.Name = "/my-app"
    set resource.ProcessorClass = "WebApplication"
    set resource.Module = module
    set iterator = attributes.%GetIterator()
    while iterator.%GetNext(.key, .value) {
        do resource.Attributes.SetAt(value, key)
    }
    return resource.Processor
}

}
