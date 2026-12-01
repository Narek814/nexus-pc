using System.Xml.Linq;

namespace Nexus.Tests;

/// <summary>
/// WIN-ICON: the owner's logo (Nexus.Tray/Assets/NexusPC.ico) is the exe icon of the tray and the installer
/// and is embedded in the tray for Theme.CreateIcon. Nexus.Tray is not referenced by the tests, so this checks
/// the file and the project wiring (runs on Linux); drawing the tray icon itself is checked on Windows.
/// </summary>
public sealed class AppIconTests
{
    private static readonly int[] RequiredSizes = [16, 20, 24, 32, 40, 48, 64, 256];

    private static string WindowsFolder()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !File.Exists(Path.Combine(dir.FullName, "Nexus.slnx")))
        {
            dir = dir.Parent;
        }
        return dir?.FullName ?? throw new InvalidOperationException("windows/ folder not found");
    }

    private static string IconPath() => Path.Combine(WindowsFolder(), "Nexus.Tray", "Assets", "NexusPC.ico");

    [Fact]
    public void IconFileHasAllSizesWithAlpha()
    {
        var bytes = File.ReadAllBytes(IconPath());
        Assert.Equal(0, BitConverter.ToUInt16(bytes, 0));
        Assert.Equal(1, BitConverter.ToUInt16(bytes, 2)); // type 1 = icon
        int count = BitConverter.ToUInt16(bytes, 4);
        var sizes = new List<int>();
        for (var i = 0; i < count; i++)
        {
            var entry = 6 + i * 16;
            sizes.Add(bytes[entry] == 0 ? 256 : bytes[entry]);
            Assert.Equal(32, BitConverter.ToUInt16(bytes, entry + 6)); // 32 bpp: transparent corners
            var length = BitConverter.ToInt32(bytes, entry + 8);
            var offset = BitConverter.ToInt32(bytes, entry + 12);
            Assert.True(offset + length <= bytes.Length);
        }
        Assert.Equal(RequiredSizes, sizes.Order().ToArray());
    }

    [Fact]
    public void TrayUsesIconAsAppIconAndEmbedsIt()
    {
        var project = XDocument.Load(Path.Combine(WindowsFolder(), "Nexus.Tray", "Nexus.Tray.csproj"));
        Assert.Equal(@"Assets\NexusPC.ico", project.Descendants("ApplicationIcon").Single().Value);
        Assert.Contains(project.Descendants("EmbeddedResource"), e =>
            (string?)e.Attribute("Include") == @"Assets\NexusPC.ico" && (string?)e.Attribute("LogicalName") == "NexusPC.ico");
        var theme = File.ReadAllText(Path.Combine(WindowsFolder(), "Nexus.Tray", "Theme.cs"));
        Assert.Contains("LogoResource = \"NexusPC.ico\"", theme, StringComparison.Ordinal);
    }

    [Fact]
    public void SetupUsesTheSameIcon()
    {
        var project = XDocument.Load(Path.Combine(WindowsFolder(), "Nexus.Setup", "Nexus.Setup.csproj"));
        var icon = project.Descendants("ApplicationIcon").Single().Value;
        var full = Path.GetFullPath(Path.Combine(WindowsFolder(), "Nexus.Setup", icon.Replace('\\', Path.DirectorySeparatorChar)));
        Assert.Equal(Path.GetFullPath(IconPath()), full);
    }
}
