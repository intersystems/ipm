Include %IPM.Common

/// Rewrites module manifests (module.xml) for packaging.
Class %IPM.Utils.Manifest
{

/// Rewrites the module.xml at path to require the current platform version.
ClassMethod PinFile(path As %String)
{
    set manifest = ##class(%Stream.FileBinary).%New()
    $$$ThrowOnError(manifest.LinkToFile(path))
    set pinned = ..Transform(manifest, $$$CurrentPlatformVersion)
    kill manifest
    set manifest = ##class(%Stream.FileBinary).%New()
    $$$ThrowOnError(manifest.LinkToFile(path))
    $$$ThrowOnError(manifest.CopyFromAndSave(pinned))
}

/// Returns a copy of manifest that requires platformVersion. With a checksum, the copy is also
/// marked as a database package and carries the SHA-256 checksum.
/// Takes a module.xml file or a bare Module element. The result is encoded bytes, not characters.
ClassMethod Transform(
    manifest As %Stream.Object,
    platformVersion As %String,
    checksum As %String = "") As %Stream.Object
{
    set xData = ##class(%Dictionary.CompiledXData).IDKEYOpen($classname(), "ManifestTransform", , .sc)
    $$$ThrowOnError(sc)
    $$$ThrowOnError(##class(%XML.XSLT.CompiledStyleSheet).CreateFromStream(xData.Data, .compiled))

    set params("checksum") = checksum
    set params("platformVersion") = platformVersion
    $$$ThrowOnError(manifest.Rewind())
    $$$ThrowOnError(##class(%XML.XSLT.Transformer).TransformStreamWithCompiledXSL(manifest, compiled, .transformed, , .params, , , 1))
    return transformed
}

/// Used by Transform(), which passes the checksum and platformVersion parameters.
XData ManifestTransform
{
<xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
  <xsl:output method="xml" indent="no"/>
  <xsl:strip-space elements="*"/>
  <xsl:param name="checksum"/>
  <xsl:param name="platformVersion"/>

  <!-- Identity transform -->
  <xsl:template match="@*|node()">
    <xsl:copy><xsl:apply-templates select="@*|node()"/></xsl:copy>
  </xsl:template>

  <!-- Export: each child on its own line, 2-space indent -->
  <xsl:template match="*[local-name()='Export']">
    <xsl:copy>
      <xsl:apply-templates select="@*"/>
      <xsl:for-each select="*">
        <xsl:text>&#10;  </xsl:text>
        <xsl:apply-templates select="."/>
      </xsl:for-each>
      <xsl:text>&#10;</xsl:text>
    </xsl:copy>
  </xsl:template>

  <!-- Document: each child on its own line, 4-space indent -->
  <xsl:template match="*[local-name()='Document']">
    <xsl:copy>
      <xsl:apply-templates select="@*"/>
      <xsl:for-each select="*">
        <xsl:text>&#10;    </xsl:text>
        <xsl:apply-templates select="."/>
      </xsl:for-each>
      <xsl:text>&#10;  </xsl:text>
    </xsl:copy>
  </xsl:template>

  <!-- Module: each child on its own line, 6-space indent.
       Drop what is re-injected: Checksum, SystemRequirements, and Packaging for a database package.
       After Version, inject Packaging and Checksum when there is a checksum, then SystemRequirements. -->
  <xsl:template match="*[local-name()='Module']">
    <xsl:copy>
      <xsl:apply-templates select="@*"/>
      <xsl:for-each select="*[local-name()!='Checksum' and local-name()!='SystemRequirements' and ($checksum = '' or local-name()!='Packaging')]">
        <xsl:text>&#10;      </xsl:text>
        <xsl:apply-templates select="."/>
        <xsl:if test="local-name()='Version'">
          <xsl:if test="$checksum != ''">
            <xsl:text>&#10;      </xsl:text>
            <xsl:element name="Packaging" namespace="{namespace-uri(..)}">database</xsl:element>
            <xsl:text>&#10;      </xsl:text>
            <xsl:element name="Checksum" namespace="{namespace-uri(..)}">
              <xsl:attribute name="Algorithm">SHA-256</xsl:attribute><xsl:value-of select="$checksum"/></xsl:element>
          </xsl:if>
          <xsl:text>&#10;      </xsl:text>
          <xsl:element name="SystemRequirements" namespace="{namespace-uri(..)}">
            <xsl:attribute name="Version"><xsl:value-of select="$platformVersion"/></xsl:attribute>
            <!-- Carry all non-Version attributes from any existing SystemRequirements element -->
            <xsl:for-each select="../*[local-name()='SystemRequirements']/@*[local-name()!='Version']">
              <xsl:copy/>
            </xsl:for-each>
          </xsl:element>
        </xsl:if>
      </xsl:for-each>
      <xsl:text>&#10;    </xsl:text>
    </xsl:copy>
  </xsl:template>
</xsl:stylesheet>
}

}
