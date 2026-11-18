/// A class with a syntax error for testing failed dependency installs.
Class ModeTestFailDep.Bad
{

ClassMethod Test()
{
    // Missing closing brace to cause syntax error
    if 1 {
        write "test"
}

}
