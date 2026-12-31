namespace Nexus.Tests;

/// <summary>
/// The desktop theme exists twice (Nexus.Tray and, as a copy, Nexus.Setup). WinForms is not referenced by the tests,
/// so these check the sources; how the windows actually look is checked on Windows.
/// </summary>
public class ThemeTests
{
    private static string Source(string project)
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir is not null; dir = dir.Parent)
        {
            var file = Path.Combine(dir.FullName, "windows", project, "Theme.cs");
            if (File.Exists(file))
            {
                return File.ReadAllText(file).ReplaceLineEndings("\n");
            }
        }
        throw new FileNotFoundException("Theme.cs not found.");
    }

    /// <summary>The class itself, without usings, namespace and the "this is a copy" comment.</summary>
    private static string Body(string source) => source[source.IndexOf("/// <summary>", StringComparison.Ordinal)..];

    [Fact]
    public void SetupThemeIsACopyOfTheTrayTheme() => Assert.Equal(Body(Source("Nexus.Tray")), Body(Source("Nexus.Setup")));

    [Fact]
    public void TextAndLayoutPanelsHaveNoBackgroundOfTheirOwn()
    {
        var theme = Source("Nexus.Tray");
        var rule = theme.IndexOf("case Label or CheckBox or RadioButton or Panel:", StringComparison.Ordinal);
        // TabPage derives from Panel and must be matched first, so it stays opaque.
        Assert.True(rule > theme.IndexOf("case TabControl or TabPage:", StringComparison.Ordinal));
        Assert.Contains("control.BackColor = Color.Transparent;", theme[rule..], StringComparison.Ordinal);
        // A button inside a transparent panel must not be cleared with the panel's color (that paints black).
        Assert.DoesNotContain("g.Clear(button.Parent", theme, StringComparison.Ordinal);
    }
}
