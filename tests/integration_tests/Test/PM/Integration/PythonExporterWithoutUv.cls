/// An exporter on a machine that does not have uv
Class Test.PM.Integration.PythonExporterWithoutUv Extends %IPM.Python.Exporter
{

Method FindUv() As %List [ Private ]
{
    quit ""
}

}
