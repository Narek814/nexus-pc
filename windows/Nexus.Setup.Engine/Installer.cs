using System.Diagnostics;
using System.IO.Compression;
using System.Runtime.Versioning;
using System.Security.AccessControl;
using System.Security.Cryptography.X509Certificates;
using System.Security.Principal;
using Microsoft.Win32;
using Nexus.Core.Storage;
using Nexus.Windows;

namespace Nexus.Setup;

[SupportedOSPlatform("windows")]
internal sealed class Installer(SetupOptions options, TextWriter log, ISetupUi ui, System.Reflection.Assembly package) : IInstallServices
{
    private readonly string _system32 = Environment.SystemDirectory;
    private readonly string _programFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
    private string Root => SetupPlan.InstallRoot(_programFiles);

    public int Run()
    {
        if (!new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator))
        {
            return Fail(SetupFailure.Generic, "Нужны права администратора: запустите установщик ещё раз и нажмите «Да» в окне Windows.", 2);
        }
        if (options.DataDirectory is { } command)
        {
            return DataDirectoryCommand.Run(command, new InstallerConsole(ui, log)); // takes the protected lock itself
        }
        // Installation and removal hold the same protected lock as the datadir commands for their whole run (N2):
        // none of them can work on the data folder or the service while another one does.
        return ExclusiveRun.Run(new ProtectedDataDirectoryLock(), text => Fail(SetupFailure.Generic, SetupPlan.LockRefusalText(text), 0), SetupPlan.ExitLockedByAnotherRun,
            () => options.Uninstall ? Uninstall() : Install());
    }

    private int Install()
    {
        log.WriteLine("Nexus PC — установка");
        ui.Title("Nexus PC — установка", banner: !options.Quiet);
        using var payload = OpenPayload();
        var payloadCode = InstallSteps.CheckPayload(payload, ui, log);
        if (payloadCode is not null || payload is null)
        {
            return payloadCode ?? 3;
        }
        var newVersion = ReadVersion(payload);

        // Before anything else is changed on disk (and before the service is stopped).
        using (var report = new StringWriter())
        {
            var refused = DataDirectoryGate(DataDirectory, report);
            if (refused is { } code)
            {
                return Fail(SetupFailure.DataFolder, report.ToString().TrimEnd(), code);
            }
        }

        // T5 sections 1 and 2 (stage U1): unpack into a checked, protected staging folder in Program Files (not %TEMP%) and
        // verify every written file against manifest.json, all before the service is stopped or anything installed is changed.
        var manifest = ReadManifest(payload);
        if (manifest is null)
        {
            return Fail(SetupFailure.Package, SetupPlan.ManifestBrokenText, 3);
        }
        if (PayloadManifest.CheckArchive(payload, manifest) is { } mismatch)
        {
            log.WriteLine("manifest: " + mismatch);
            return Fail(SetupFailure.Package, SetupPlan.ManifestBrokenText, 3);
        }
        var fs = new DataDirectoryFileSystem();
        var required = PayloadManifest.RequiredFreeBytes(manifest);
        if (fs.AvailableBytes(_programFiles) < required)
        {
            return Fail(SetupFailure.Generic, SetupPlan.NotEnoughSpaceText(required), 3);
        }
        // T5 section 3: an interrupted earlier run is finished or undone first, from its journal — only after the
        // install root itself passed the path checks (nothing is moved inside a folder others could change).
        if (Directory.Exists(Root))
        {
            try
            {
                StagingDirectory.CheckInstallRoot(Root);
            }
            catch (StagingRefusedException refused)
            {
                log.WriteLine("install root refused: " + refused.Message);
                return Fail(SetupFailure.UnsafePath, SetupPlan.UnsafeInstallPathText(Root), SetupPlan.ExitUnsafeInstallPath);
            }
            var recovery = new InstallTransaction(new WindowsInstallFileSystem(), this, Root, log).Recover();
            log.WriteLine("Recovery of earlier runs: " + recovery);
            if (recovery == RecoveryResult.Failed)
            {
                return Fail(SetupFailure.Recovery, SetupPlan.RecoveryFailedText, SetupPlan.ExitRecoveryIncomplete);
            }
            if (recovery == RecoveryResult.JournalUnreadable)
            {
                return Fail(SetupFailure.Recovery, SetupPlan.JournalUnreadableText(InstallJournal.PathIn(Root)), SetupPlan.ExitRecoveryIncomplete);
            }
        }
        StagingDirectory staging;
        try
        {
            staging = StagingDirectory.Create(Root, log);
        }
        catch (StagingRefusedException refused)
        {
            log.WriteLine("staging refused: " + refused.Message);
            return Fail(SetupFailure.UnsafePath, SetupPlan.UnsafeInstallPathText(Root), SetupPlan.ExitUnsafeInstallPath);
        }
        using (staging)
        {
            FileStream? pawnIoHold;
            try
            {
                ui.Stage(SetupStage.Files);
                ui.StepStarted("Распаковываю и проверяю файлы", sameLine: true);
                pawnIoHold = staging.Extract(payload, manifest, manifest.Any(e => e.Path == SetupPlan.PawnIoSetup) ? SetupPlan.PawnIoSetup : null);
                ui.StepDone();
            }
            catch (PayloadRejectedException rejected)
            {
                ui.StepAborted();
                log.WriteLine("payload rejected: " + rejected.Message);
                return Fail(SetupFailure.Package, SetupPlan.ManifestBrokenText, 3);
            }
            using (pawnIoHold)
            {
                return InstallStaged(payload, newVersion, staging, pawnIoHold);
            }
        }
    }

    private static IReadOnlyList<ManifestEntry>? ReadManifest(ZipArchive payload)
    {
        if (payload.GetEntry(PayloadManifest.FileName) is not { } entry)
        {
            return null;
        }
        using var stream = entry.Open();
        return PayloadManifest.Read(stream); // never more than 4 MB + 1 byte, whatever the entry header says
    }

    private int InstallStaged(ZipArchive payload, string newVersion, StagingDirectory staging, FileStream? pawnIoHold)
    {
        var agentExe = SetupPlan.AgentExe(Root);
        var oldVersion = File.Exists(agentExe) ? FileVersionInfo.GetVersionInfo(agentExe).ProductVersion?.Split('+')[0] : null;
        log.WriteLine(InstallSteps.WelcomeText(oldVersion, newVersion));
        ui.Welcome(oldVersion, newVersion);

        // T5 section 3, stages U2–U6: atomic replacement with a journal and rollback at every stage.
        var transaction = new InstallTransaction(new WindowsInstallFileSystem(), this, Root, log, title =>
        {
            ui.StepStarted(title, sameLine: false);
            log.WriteLine("== " + title);
        });
        var components = SetupPlan.Parts.Where(p => Directory.Exists(Path.Combine(staging.Path, p))).ToList();
        TransactionOutcome outcome;
        ui.Stage(SetupStage.Service);
        ui.CanCancel = false;
        try
        {
            outcome = transaction.Run(staging.Path, components, () =>
            {
                if (File.Exists(SetupPlan.OpenRgbExe(Root)))
                {
                    ImportOpenRgbSettings(); // R11-1 recheck failure → rollback, exit code 6
                }
                ((IInstallServices)this).Register();
            });
        }
        catch (UnsafeInstallObjectException unsafeObject)
        {
            // Only the first journal write is outside the stages; nothing was changed yet.
            log.WriteLine("install folder object refused: " + unsafeObject.Message);
            return Fail(SetupFailure.UnsafePath, SetupPlan.UnsafeInstallPathText(Root), SetupPlan.ExitUnsafeInstallPath);
        }
        switch (outcome.Result)
        {
            case TransactionResult.RecoveryFailed:
                staging.Keep();
                log.WriteLine($"{outcome.Stage}: {outcome.Error?.Message}");
                return Fail(SetupFailure.Recovery, SetupPlan.RecoveryFailedText, SetupPlan.ExitRecoveryIncomplete);
            case TransactionResult.RolledBack:
                log.WriteLine($"{outcome.Stage}: {outcome.Error}");
                ui.StepAborted();
                var rolledBack = SetupPlan.RolledBackText(oldVersion is not null, outcome.Error?.Message, outcome.OldHealthProblem);
                if (outcome.Error is DataDirectoryRecheckException refused)
                {
                    rolledBack = refused.Message + Environment.NewLine + rolledBack;
                }
                return Fail(InstallSteps.RollbackFailure(oldVersion is not null, outcome.Error), rolledBack,
                    outcome.Error is DataDirectoryRecheckException recheck ? recheck.ExitCode : 5);
        }

        // U7: PawnIO after the main installation; a failure there does not roll anything back.
        if (pawnIoHold is not null)
        {
            ui.Stage(SetupStage.PawnIo);
            Step("Драйвер PawnIO (температура процессора, подсветка платы и памяти)", () => InstallPawnIo(pawnIoHold, staging.LocalPath(SetupPlan.PawnIoSetup)));
        }
        pawnIoHold?.Dispose();
        var left = transaction.Finish(staging.Path);
        log.WriteLine(left.Count == 0
            ? "Journal: committed; staging, old folders and journal removed"
            : "Journal: committed; left for the next run to remove: " + string.Join(", ", left));

        if (!options.NoTray && !options.DeferTray)
        {
            ui.Stage(SetupStage.Tray);
            Step("Запускаю Nexus PC в трее и включаю автозапуск", () => FinishTray(start: true));
        }

        CheckNetworks();

        Say("");
        log.WriteLine("Готово. Nexus PC работает.");
        ui.Success("Готово. Nexus PC работает.");
        Say(oldVersion is null
            ? "Дальше: значок «N» у часов → «Подключить iPhone…» и отсканируйте QR-код в приложении Nexus PC."
            : "iPhone подключится сам. Если приложение было открыто — потяните главный экран вниз.");
        return 0;
    }

    /// <summary>
    /// Autostart at sign-in, and the tray started now when <paramref name="start"/> (through Explorer, normal rights).
    /// The installation's own tray step; the wizard calls it after its last page instead (<see cref="SetupOptions.DeferTray"/>).
    /// </summary>
    internal void FinishTray(bool start)
    {
        using (var run = Registry.CurrentUser.CreateSubKey(SetupPlan.RunKey))
        {
            run.SetValue(SetupPlan.RunValue, $"\"{SetupPlan.TrayExe(Root)}\"");
        }
        if (start)
        {
            StartTray();
        }
    }

    /// <summary>Installed version (null: not installed) and the version in this installer, for the wizard's first page. Reads only.</summary>
    internal static (string? Installed, string Packaged) Versions(System.Reflection.Assembly package)
    {
        var agentExe = SetupPlan.AgentExe(SetupPlan.InstallRoot(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles)));
        var installed = File.Exists(agentExe) ? FileVersionInfo.GetVersionInfo(agentExe).ProductVersion?.Split('+')[0] : null;
        var stream = package.GetManifestResourceStream("payload.zip");
        if (stream is null)
        {
            return (installed, "dev");
        }
        using var zip = new ZipArchive(stream, ZipArchiveMode.Read);
        return (installed, ReadVersion(zip));
    }

    private int Uninstall()
    {
        var title = options.Purge ? "Nexus PC — полное удаление (вместе с данными)" : "Nexus PC — удаление (данные и сопряжения сохраняются)";
        log.WriteLine(title);
        ui.Title(title, banner: false);
        // Removing the service in the middle of a repair would leave nothing to finish it with (and --purge would
        // take the folder the journal refers to). Refuse, changing nothing, until the repair is finished.
        if (UnfinishedRepairBlocksUninstall(DataDirectory) is { } blocked)
        {
            return Fail(SetupFailure.DataFolder, blocked, SetupPlan.ExitDataDirectoryUntrusted);
        }
        Step("Останавливаю Nexus PC", () =>
        {
            StopTray();
            StopService();
        });
        Step("Закрываю оставшиеся процессы агента", () =>
        {
            StopLeftoverAgents();
            StopBundledOpenRgb();
        });
        Step("Удаляю службу", () => RunQuiet(SetupPlan.ScDelete(_system32)));
        Step("Удаляю правило брандмауэра", () =>
        {
            RunQuiet(SetupPlan.FirewallDelete(_system32));
            RemoveLegacyFirewallRule();
        });
        Step("Отключаю автозапуск", () =>
        {
            using var run = Registry.CurrentUser.OpenSubKey(SetupPlan.RunKey, writable: true);
            run?.DeleteValue(SetupPlan.RunValue, throwOnMissingValue: false);
        });
        Step("Удаляю ярлык из меню «Пуск»", () =>
        {
            var shortcut = SetupPlan.StartMenuShortcut(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms));
            if (File.Exists(shortcut))
            {
                File.Delete(shortcut);
            }
        });
        Step("Удаляю файлы программы", () => Retry(DeleteInstallRoot));
        if (options.Purge)
        {
            Step("Удаляю данные (сопряжения, автоматизации, историю) и сертификат", () =>
            {
                var data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "NexusPC");
                if (Directory.Exists(data))
                {
                    Directory.Delete(data, recursive: true);
                }
                using var store = new X509Store(StoreName.My, StoreLocation.LocalMachine);
                store.Open(OpenFlags.ReadWrite);
                foreach (var cert in store.Certificates.Where(c => c.Subject.StartsWith("CN=Nexus PC Agent ", StringComparison.Ordinal)).ToList())
                {
                    store.Remove(cert);
                    cert.Dispose();
                }
            });
            Say("Ваш список программ и профилей остаётся в %LOCALAPPDATA%\\NexusPC — удалите папку вручную, если не нужен.");
            var backups = SetupPlan.RemainingBackups(DataDirectory);
            if (backups.Count > 0)
            {
                Say("Резервные копии папки данных не удаляются автоматически. Остались (удалите вручную, если не нужны):");
                foreach (var backup in backups)
                {
                    Say("  " + DataText.Clean(backup, 400));
                }
            }
        }
        // Last: while anything above failed, Settings → Apps still offers the removal again.
        Step("Удаляю Nexus PC из списка «Параметры → Приложения»", RemoveUninstallEntry);
        Say("Драйвер PawnIO не удаляется: им могут пользоваться другие программы. Удалить: Параметры → Приложения → PawnIO.");
        Say("Готово.");
        return 0;
    }

    /// <summary>
    /// Program Files\NexusPC with everything inside. Run from Settings → Apps, this process is the installer copy in that
    /// folder and cannot delete its own file: everything else goes now, the copy and the empty folder when Windows restarts.
    /// </summary>
    private void DeleteInstallRoot()
    {
        if (!Directory.Exists(Root))
        {
            return;
        }
        var self = Environment.ProcessPath;
        if (self is null || !SetupPlan.IsInside(self, Root))
        {
            Directory.Delete(Root, recursive: true);
            return;
        }
        foreach (var directory in Directory.GetDirectories(Root))
        {
            Directory.Delete(directory, recursive: true);
        }
        foreach (var file in Directory.GetFiles(Root).Where(f => !string.Equals(f, self, StringComparison.OrdinalIgnoreCase)))
        {
            File.Delete(file);
        }
        AtomicMove.DeleteAfterRestart(self);
        AtomicMove.DeleteAfterRestart(Root); // after the file: Windows removes them in this order
        log.WriteLine($"Running from {self}: it and {Root} are removed when Windows restarts");
    }

    /// <summary>Stage U4 (inside the transaction): installer copy and Settings → Apps entry (<see cref="UninstallRegistration.Write"/>).</summary>
    private void RegisterUninstallEntry()
    {
        var agentExe = SetupPlan.AgentExe(Root);
        var version = File.Exists(agentExe) ? FileVersionInfo.GetVersionInfo(agentExe).ProductVersion?.Split('+')[0] ?? "" : "";
        // S-2: the copy comes from the handle NexusPC-Setup.exe opened on itself at the start of Main, not from the path.
        UninstallRegistration.Write(Registry.LocalMachine, SetupPlan.UninstallKey, Root, version,
            SelfImage.Current ?? throw new InvalidOperationException("installer image not held"), log);
    }

    private void RemoveUninstallEntry() => UninstallRegistration.Remove(Registry.LocalMachine, SetupPlan.UninstallKey, Root, Environment.ProcessPath, log);

    /// <summary>"Nexus PC" in the Start menu (to start the tray by hand), via the Windows Script Host shell object.</summary>
    private void CreateStartMenuShortcut()
    {
        var path = SetupPlan.StartMenuShortcut(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms));
        try
        {
            var shellType = Type.GetTypeFromProgID("WScript.Shell") ?? throw new InvalidOperationException("WScript.Shell");
            dynamic shell = Activator.CreateInstance(shellType)!;
            try
            {
                dynamic link = shell.CreateShortcut(path);
                link.TargetPath = SetupPlan.TrayExe(Root);
                link.WorkingDirectory = Path.GetDirectoryName(SetupPlan.TrayExe(Root));
                link.Description = "Nexus PC — управление ПК с iPhone";
                link.Save();
                System.Runtime.InteropServices.Marshal.FinalReleaseComObject(link);
            }
            finally
            {
                System.Runtime.InteropServices.Marshal.FinalReleaseComObject(shell);
            }
        }
        catch (Exception ex) when (ex is InvalidOperationException or System.Runtime.InteropServices.COMException or UnauthorizedAccessException)
        {
            log.WriteLine("Start menu shortcut not created: " + ex.Message); // optional: the tray autostarts anyway
        }
    }

    private static string DataDirectory =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "NexusPC");

    /// <summary>Silent install of the driver, unless it is already there (its installer refuses a second install).</summary>
    private void InstallPawnIo(FileStream held, string stagedSetup)
    {
        using (var key = Registry.LocalMachine.OpenSubKey(SetupPlan.PawnIoUninstallKey))
        {
            if (key is not null)
            {
                ui.StepNote("уже установлен — ", important: false);
                return;
            }
        }
        // T5 section 4: the file written to staging and held with FileShare.Read since then; checked through that handle.
        PawnIoRun run;
        try
        {
            run = PawnIoRunner.Run(held, stagedSetup, PawnIoPin.FromAssembly(package), SetupPlan.InstallPawnIo(stagedSetup).Args, log, TimeSpan.FromMinutes(10));
        }
        catch (System.ComponentModel.Win32Exception ex)
        {
            log.WriteLine("PawnIO not started: " + ex.Message); // stage U7: not fatal, as before
            run = new PawnIoRun(false, null, false, ex.Message);
        }
        if (!run.Started || run.Exit is null)
        {
            // Not fatal (stage U7): everything else works; CPU temperature and some lighting show "unavailable".
            ui.StepNote(SetupPlan.PawnIoNotVerifiedText, important: true);
            return;
        }
        if (run.RevocationUnknown)
        {
            ui.StepNote(SetupPlan.PawnIoRevocationUnknownText, important: true);
        }
        if (run.Exit != 0)
        {
            ui.StepNote($"не установился (код {run.Exit}); температура процессора и подсветка платы будут недоступны — ", important: true);
        }
    }

    /// <summary>
    /// Zone sizes, settings and profiles from a standalone OpenRGB of the person running the installer
    /// (%APPDATA%\OpenRGB) go to the copy the service runs, once; plugins never do.
    /// </summary>
    private void ImportOpenRgbSettings()
    {
        // Runs only after DataDirectoryGate accepted (or created) the data folder.
        var source = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "OpenRGB");
        var target = Path.Combine(DataDirectory, "OpenRGB");
        var files = SetupPlan.OpenRgbFilesToImport(source, target);
        var fs = new DataDirectoryFileSystem();
        foreach (var relative in files)
        {
            var destination = Path.Combine(target, relative);
            CreateOwnedDirectories(fs, DataDirectory, Path.GetDirectoryName(destination)!);
            // Every imported file is a new file owned by Administrators (not by the account running the
            // installer), access inherited, put in place by rename: an existing file is replaced, not rewritten.
            var temp = destination + ".import-tmp";
            if (File.Exists(temp))
            {
                File.Delete(temp);
            }
            using (var input = File.OpenRead(Path.Combine(source, relative)))
            using (var output = fs.CreateFile(temp))
            {
                input.CopyTo(output);
                fs.FlushToDisk(output);
            }
            File.Move(temp, destination, overwrite: true);
        }
        log.WriteLine($"OpenRGB settings imported: {files.Count} file(s) from {source}");
        // The folder must still pass the start-up check of the service after the import.
        RecheckAfterImport(DataDirectory, DataRepairEnvironment.ReadPrivileges);
        if (files.Count > 0)
        {
            ui.StepNote("перенесены из вашего OpenRGB — ", important: false);
        }
    }

    /// <summary>
    /// The check again after the OpenRGB import: any refusal of <see cref="DataDirectoryGate(string, TextWriter, IReadOnlyList{string})"/>
    /// (including missing privileges) becomes <see cref="DataDirectoryRecheckException"/> with the gate's recheck text
    /// (service stopped, program files updated: no "nothing changed") and its exit code. Tests only pass other <paramref name="privileges"/>.
    /// </summary>
    internal static void RecheckAfterImport(string path, IReadOnlyList<string> privileges)
    {
        using var check = new StringWriter();
        if (DataDirectoryGate(path, check, privileges, recheck: true) is { } code)
        {
            throw new DataDirectoryRecheckException(code, check.ToString().TrimEnd());
        }
    }

    private static void CreateOwnedDirectories(DataDirectoryFileSystem fs, string root, string directory)
    {
        if (Directory.Exists(directory) || DataDirectoryPolicy.SamePath(directory, root))
        {
            return;
        }
        CreateOwnedDirectories(fs, root, Path.GetDirectoryName(directory)!);
        fs.CreateDirectory(directory);
    }

    /// <summary>
    /// The data folder before the installer writes anything: missing — created with owner Administrators and
    /// a protected SYSTEM/Administrators DACL in one call (ERROR_ALREADY_EXISTS means it is there, not that it
    /// is fine); present — the same handle-based check as the service (SYSTEM, Administrators, TrustedInstaller
    /// only, no links, no hard links, no non-empty OpenRGB plugins). Null to go on; otherwise the exit code,
    /// with nothing changed. Shared code: Nexus.Core.Storage and Nexus.Windows, no copy here.
    /// </summary>
    internal static int? DataDirectoryGate(string path, TextWriter output) => DataDirectoryGate(path, output, DataRepairEnvironment.ReadPrivileges);

    /// <summary>Tests only pass other <paramref name="privileges"/> (a name Windows does not know, to see the refusal).</summary>
    internal static int? DataDirectoryGate(string path, TextWriter output, IReadOnlyList<string> privileges) => DataDirectoryGate(path, output, privileges, recheck: false);

    /// <summary><paramref name="recheck"/>: the check again after the OpenRGB import; only the "stopped" wording differs (SetupPlan.GateStoppedText).</summary>
    internal static int? DataDirectoryGate(string path, TextWriter output, IReadOnlyList<string> privileges, bool recheck)
    {
        var error = DataDirectoryFileSystem.TryCreateProtectedDirectory(path, withOwner: true);
        if (error == 0)
        {
            return null;
        }
        if (!DataDirectoryFileSystem.IsAlreadyExists(error))
        {
            throw new IOException($"Не удалось создать папку данных {path}: {new System.ComponentModel.Win32Exception(error).Message}");
        }
        DataScan scan;
        IReadOnlyList<UnfinishedRepair> unfinished;
        var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(path));
        using (var enabled = DataRepairEnvironment.EnablePrivileges(privileges))
        {
            // Without them the check cannot see protected objects: refuse instead of checking partly (R10-2).
            if (SetupPlan.MissingPrivilegesText(enabled.Missing, uninstall: false, recheck) is { } refusal)
            {
                output.WriteLine(refusal);
                return SetupPlan.ExitDataDirectoryUntrusted;
            }
            var fs = new DataDirectoryFileSystem();
            scan = DataDirectoryScanner.Scan(fs, root, DataDirectoryPolicy.TrustedSids);
            unfinished = [.. new DataDirectoryRepair(fs, new NullConsole(), TimeProvider.System).FindUnfinished(root).Where(r => !r.Foreign)];
        }
        if (scan.Trusted && unfinished.Count == 0)
        {
            return null;
        }
        if (unfinished.Count > 0)
        {
            output.WriteLine($"Восстановление папки данных {path} не завершено. {SetupPlan.GateStoppedText(recheck)}");
            foreach (var repair in unfinished)
            {
                var backup = DataText.Clean(repair.Backup, 400);
                if (repair.State == RepairJournal.Restored)
                {
                    output.WriteLine($"  Права возвращены, восстановление не завершено ({backup}).");
                    output.WriteLine("  Завершить:       NexusPC-Setup.exe --datadir-repair (новое исправление)");
                    output.WriteLine($"  или, если папка исправлена вручную: NexusPC-Setup.exe --datadir-finalize \"{backup}\"");
                    continue;
                }
                if (repair.State is DataDirectoryRepair.Tampered or DataDirectoryRepair.TooManyBackups)
                {
                    output.WriteLine($"  {backup}: {DataText.Clean(repair.Detail, 400)}");
                    output.WriteLine("  Что делать: " + DataDirectoryRepair.FinishCommand(repair) + " (docs/SETUP.md, «Восстановление папки данных»).");
                    continue;
                }
                if (repair.State == RepairJournal.RestoreFailed)
                {
                    output.WriteLine($"  Повторить возврат прав: NexusPC-Setup.exe --datadir-restore-acl \"{backup}\"");
                    continue;
                }
                output.WriteLine($"  Продолжить:      NexusPC-Setup.exe --datadir-repair --continue \"{backup}\"");
                output.WriteLine($"  Вернуть права:   NexusPC-Setup.exe --datadir-restore-acl \"{backup}\"");
            }
            output.WriteLine("Команды выполняются в командной строке от имени администратора. Подробно: docs/SETUP.md, «Восстановление папки данных».");
            return SetupPlan.ExitDataDirectoryUntrusted;
        }
        output.WriteLine($"Папка данных Nexus PC {path} защищена не так, как нужно. {SetupPlan.GateStoppedText(recheck)}");
        output.WriteLine("Найдено:");
        foreach (var violation in scan.Violations.Take(50))
        {
            output.WriteLine("  " + violation);
        }
        if (scan.Violations.Count > 50)
        {
            output.WriteLine($"  … и ещё {scan.Violations.Count - 50}");
        }
        output.WriteLine("Что делать: откройте командную строку от имени администратора, остановите службу Nexus PC, если она есть, и выполните");
        output.WriteLine("  NexusPC-Setup.exe --datadir-check    — подробный отчёт, ничего не меняет;");
        output.WriteLine("  NexusPC-Setup.exe --datadir-repair   — резервная копия, затем исправление прав.");
        output.WriteLine(scan.Repairable
            ? "Потом запустите установщик ещё раз. Подробно: docs/SETUP.md, «Восстановление папки данных»."
            : $"Автоматическое исправление откажется: в папке найдены {string.Join(", ", DataDirectoryRepair.BlockingKinds(scan).Select(SetupPlan.BlockingKindText))}. Разберите это вручную (docs/SETUP.md, «Восстановление папки данных»).");
        return SetupPlan.ExitDataDirectoryUntrusted;
    }

    /// <summary>Null when no repair of the data folder is unfinished; otherwise what to tell the person (nothing is changed).</summary>
    internal static string? UnfinishedRepairBlocksUninstall(string dataDirectory) => UnfinishedRepairBlocksUninstall(dataDirectory, DataRepairEnvironment.ReadPrivileges);

    /// <summary>Tests only pass other <paramref name="privileges"/> (a name Windows does not know, to see the refusal).</summary>
    internal static string? UnfinishedRepairBlocksUninstall(string dataDirectory, IReadOnlyList<string> privileges)
    {
        if (!Directory.Exists(dataDirectory))
        {
            return null;
        }
        IReadOnlyList<UnfinishedRepair> unfinished;
        using (var enabled = DataRepairEnvironment.EnablePrivileges(privileges))
        {
            // Without them an unfinished repair could stay unseen: refuse, the caller exits with 6 (R10-2).
            if (SetupPlan.MissingPrivilegesText(enabled.Missing, uninstall: true) is { } refusal)
            {
                return refusal;
            }
            var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(dataDirectory));
            unfinished = [.. new DataDirectoryRepair(new DataDirectoryFileSystem(), new NullConsole(), TimeProvider.System).FindUnfinished(root).Where(r => !r.Foreign)];
        }
        if (unfinished.Count == 0)
        {
            return null;
        }
        var text = new System.Text.StringBuilder();
        text.AppendLine("Удаление остановлено, ничего не изменено: восстановление папки данных не завершено.");
        foreach (var repair in unfinished)
        {
            text.AppendLine($"  {DataText.Clean(repair.Backup, 400)} ({DataText.Clean(repair.State)})");
            text.AppendLine("  Завершить: " + SetupPlan.InstallerFinishText(repair));
        }
        text.Append("Затем запустите удаление ещё раз. Подробно: docs/SETUP.md, «Восстановление папки данных».");
        return text.ToString();
    }

    private sealed class NullConsole : IRepairConsole
    {
        public void WriteLine(string text)
        {
        }

        public string? ReadLine() => null;
    }

    private sealed class InstallerConsole(ISetupUi ui, TextWriter log) : IRepairConsole
    {
        public void WriteLine(string text)
        {
            ui.Info(text);
            log.WriteLine(text);
        }

        public string? ReadLine() => ui.ReadLine();
    }

    /// <summary>The OpenRGB copy in Program Files\NexusPC (the service's server, or a window left open): its DLLs would be locked.</summary>
    private void StopBundledOpenRgb()
    {
        foreach (var process in OpenRgbProcesses(ours: true))
        {
            using (process)
            {
                try
                {
                    log.WriteLine($"Stopping bundled OpenRGB pid {process.Id}");
                    process.Kill(entireProcessTree: true);
                    process.WaitForExit(10_000);
                }
                catch (Exception ex) when (ex is InvalidOperationException or System.ComponentModel.Win32Exception)
                {
                    // already exited
                }
            }
        }
    }

    /// <summary>A separately installed OpenRGB would take the lighting devices and the SDK port.</summary>
    private void WarnAboutStandaloneOpenRgb()
    {
        var others = OpenRgbProcesses(ours: false);
        if (others.Count == 0)
        {
            return;
        }
        foreach (var process in others)
        {
            process.Dispose();
        }
        foreach (var line in InstallSteps.StandaloneOpenRgbLines)
        {
            log.WriteLine(line);
        }
        ui.Warn(SetupWarning.StandaloneOpenRgb);
    }

    private List<Process> OpenRgbProcesses(bool ours)
    {
        var folder = Path.Combine(Root, "OpenRGB") + Path.DirectorySeparatorChar;
        var found = new List<Process>();
        foreach (var process in Process.GetProcessesByName("OpenRGB"))
        {
            string? path = null;
            try
            {
                path = process.MainModule?.FileName;
            }
            catch (Exception ex) when (ex is InvalidOperationException or System.ComponentModel.Win32Exception)
            {
                // exited or inaccessible
            }
            if (path is not null && path.StartsWith(folder, StringComparison.OrdinalIgnoreCase) == ours)
            {
                found.Add(process);
            }
            else
            {
                process.Dispose();
            }
        }
        return found;
    }

    private void CheckNetworks()
    {
        var result = RunQuiet(SetupPlan.ListNetworks(_system32));
        var publicNetworks = SetupPlan.ParseNetworks(result.Output).Where(n => n.Category == "Public").ToList();
        if (publicNetworks.Count == 0)
        {
            return;
        }
        Say("");
        Say("Эти сети Windows считает общественными — в них iPhone не подключится к ПК:");
        foreach (var network in publicNetworks)
        {
            log.WriteLine(InstallSteps.NetworkLine(network));
        }
        InstallSteps.MakeChosenPrivate(ui, publicNetworks, options.Quiet, network =>
        {
            Must(SetupPlan.MakePrivate(_system32, network.Index));
            Say("    Сделано.");
        });
        Say("В кафе и других чужих сетях оставляйте «общественную» — там ПК закрыт для подключений.");
    }

    // ------------------------------------------------------------ IInstallServices (T5 section 3)

    void IInstallServices.StopAll()
    {
        StopTray();
        StopService();
        StopLeftoverAgents();
        StopBundledOpenRgb();
        WarnAboutStandaloneOpenRgb();
    }

    void IInstallServices.StartBack()
    {
        try
        {
            if (RunQuiet(SetupPlan.ScQuery(_system32)).Exit != 1060 && File.Exists(SetupPlan.AgentExe(Root)))
            {
                RunQuiet(SetupPlan.ScStart(_system32));
                WaitForState(4, TimeSpan.FromSeconds(30));
            }
            if (!options.NoTray && File.Exists(SetupPlan.TrayExe(Root)))
            {
                StartTray();
            }
        }
        catch (Exception e) when (e is InvalidOperationException or IOException or System.ComponentModel.Win32Exception)
        {
            log.WriteLine("Starting the installed version again: " + e.Message);
        }
    }

    void IInstallServices.Register()
    {
        var agentExe = SetupPlan.AgentExe(Root);
        var exists = RunQuiet(SetupPlan.ScQuery(_system32)).Exit != 1060; // ERROR_SERVICE_DOES_NOT_EXIST
        Must(exists ? SetupPlan.ScConfig(_system32, agentExe) : SetupPlan.ScCreate(_system32, agentExe));
        RunQuiet(SetupPlan.ScDescription(_system32));
        foreach (var command in SetupPlan.ServiceRecovery(_system32))
        {
            Must(command); // sc failure, then sc failureflag 1 (E4-3b)
        }
        RunQuiet(SetupPlan.FirewallDelete(_system32)); // also replaces the rule made by hand earlier
        RemoveLegacyFirewallRule();
        Must(SetupPlan.FirewallAdd(_system32, agentExe));
        CreateStartMenuShortcut();
        RegisterUninstallEntry();
    }

    /// <summary>
    /// Removes the hand-made "Nexus PC Agent (Tailscale)" rule (old remote-access guide), by exact name only. Idempotent;
    /// a missing rule is fine. Deliberately not in the B-4 snapshot: a rollback never recreates it.
    /// </summary>
    internal void RemoveLegacyFirewallRule()
    {
        var (exit, _) = RunQuiet(SetupPlan.LegacyFirewallDelete(_system32));
        log.WriteLine(exit == 0
            ? $"Removed legacy firewall rule \"{SetupPlan.LegacyTailscaleFirewallRuleName}\""
            : $"Legacy firewall rule \"{SetupPlan.LegacyTailscaleFirewallRuleName}\" not present (exit {exit})");
    }

    /// <summary>
    /// B-4: sc query (exit 1060 = no such service), "netsh advfirewall firewall show rule name=…" (exit 0 only when a rule
    /// with that name exists) and the Start menu file. An unclear answer counts as "existed", so nothing is removed for it.
    /// </summary>
    RegistrationSnapshot IInstallServices.Registration()
    {
        var service = RunQuiet(SetupPlan.ScQuery(_system32)).Exit != 1060;
        var firewall = RunQuiet(SetupPlan.FirewallShow(_system32)).Exit != 1;
        var shortcut = File.Exists(SetupPlan.StartMenuShortcut(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms)));
        log.WriteLine($"Registration before: service {service}, firewall rule {firewall}, Start menu entry {shortcut}");
        return new RegistrationSnapshot(service, firewall, shortcut);
    }

    void IInstallServices.Unregister(RegistrationSnapshot before)
    {
        if (!before.Service)
        {
            StopService();
            RunQuiet(SetupPlan.ScDelete(_system32));
        }
        if (!before.FirewallRule)
        {
            RunQuiet(SetupPlan.FirewallDelete(_system32));
        }
        var shortcut = SetupPlan.StartMenuShortcut(Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms));
        if (!before.Shortcut && File.Exists(shortcut))
        {
            File.Delete(shortcut);
        }
        if (!before.Service)
        {
            // The entry and the installer copy belong to the registration of the service: no service before, so this run added them.
            RemoveUninstallEntry();
        }
        log.WriteLine($"First installation rolled back; removed only what it added (service {!before.Service}, firewall rule {!before.FirewallRule}, Start menu entry {!before.Shortcut}); data kept");
    }

    void IInstallServices.Start()
    {
        Must(SetupPlan.ScStart(_system32));
        WaitForState(4, TimeSpan.FromSeconds(30));
    }

    void IInstallServices.Stop()
    {
        StopService();
        StopLeftoverAgents();
        StopBundledOpenRgb();
    }

    /// <summary>Running, port 47800 listening, and "Nexus.Agent.exe status" answers over the admin channel; up to 60 s.</summary>
    string? IInstallServices.HealthProblem()
    {
        var deadline = DateTime.UtcNow + TimeSpan.FromSeconds(60);
        string problem;
        do
        {
            var query = RunQuiet(SetupPlan.ScQuery(_system32));
            if (SetupPlan.ServiceState(query.Exit, query.Output) != 4)
            {
                problem = "the service is not running";
            }
            else if (!System.Net.NetworkInformation.IPGlobalProperties.GetIPGlobalProperties().GetActiveTcpListeners().Any(e => e.Port == SetupPlan.Port))
            {
                problem = $"port {SetupPlan.Port} is not listening";
            }
            else if (RunQuiet(new Command(SetupPlan.AgentExe(Root), ["status"])).Exit != 0)
            {
                problem = "the admin channel does not answer status";
            }
            else
            {
                log.WriteLine("Health: service running, port listening, status answered");
                return null;
            }
            Thread.Sleep(1000);
        }
        while (DateTime.UtcNow < deadline);
        log.WriteLine("Health: " + problem);
        return problem;
    }

    /// <summary>Through Explorer, so the tray runs with normal rights, not as administrator.</summary>
    private void StartTray()
    {
        using var _ = Process.Start(new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), $"\"{SetupPlan.TrayExe(Root)}\""));
    }

    private static void StopTray()
    {
        foreach (var process in Process.GetProcessesByName("Nexus.Tray"))
        {
            using (process)
            {
                try
                {
                    process.Kill();
                    process.WaitForExit(5000);
                }
                catch (Exception ex) when (ex is InvalidOperationException or System.ComponentModel.Win32Exception)
                {
                    // already gone
                }
            }
        }
    }

    /// <summary>
    /// Nexus.Agent.exe processes still running from the install folder after the service stopped: an admin
    /// console ("Nexus.Agent.exe pair"/"status") or a service process that has not exited yet. They keep the
    /// DLLs locked, so files cannot be replaced (found on the owner's PC).
    /// </summary>
    private void StopLeftoverAgents()
    {
        var folder = Path.Combine(Root, "Agent") + Path.DirectorySeparatorChar;
        foreach (var process in Process.GetProcessesByName("Nexus.Agent"))
        {
            using (process)
            {
                try
                {
                    var path = process.MainModule?.FileName;
                    if (path is null || !path.StartsWith(folder, StringComparison.OrdinalIgnoreCase))
                    {
                        continue; // a development build elsewhere: not ours to stop
                    }
                    log.WriteLine($"Stopping leftover Nexus.Agent.exe pid {process.Id}");
                    process.Kill();
                    process.WaitForExit(15_000);
                }
                catch (Exception ex) when (ex is InvalidOperationException or System.ComponentModel.Win32Exception)
                {
                    // already exited
                }
            }
        }
    }

    private void StopService()
    {
        var query = RunQuiet(SetupPlan.ScQuery(_system32));
        if (query.Exit == 1060 || SetupPlan.ServiceState(query.Exit, query.Output) == 1)
        {
            return; // not installed, or already stopped
        }
        RunQuiet(SetupPlan.ScStop(_system32));
        WaitForState(1, TimeSpan.FromSeconds(30));
    }

    private void WaitForState(int wanted, TimeSpan timeout)
    {
        var deadline = DateTime.UtcNow + timeout;
        while (DateTime.UtcNow < deadline)
        {
            var query = RunQuiet(SetupPlan.ScQuery(_system32));
            if (SetupPlan.ServiceState(query.Exit, query.Output) == wanted)
            {
                return;
            }
            Thread.Sleep(500);
        }
        var last = RunQuiet(SetupPlan.ScQuery(_system32));
        throw new InvalidOperationException((wanted == 4 ? "служба не запустилась за 30 секунд" : "служба не остановилась за 30 секунд")
            + (SetupPlan.ServiceState(last.Exit, last.Output) is { } state ? $" (состояние {state})." : ". Состояние неизвестно: " + last.Output.Trim()));
    }

    private ZipArchive? OpenPayload()
    {
        var stream = package.GetManifestResourceStream("payload.zip");
        return stream is null ? null : new ZipArchive(stream, ZipArchiveMode.Read);
    }

    private static string ReadVersion(ZipArchive zip)
    {
        using var reader = zip.GetEntry("version.txt") is { } entry ? new StreamReader(entry.Open()) : null;
        return reader?.ReadToEnd().Trim() is { Length: > 0 } version ? version : "dev";
    }

    private static void Retry(Action action)
    {
        for (var attempt = 1; ; attempt++)
        {
            try
            {
                action();
                return;
            }
            catch (Exception ex) when (attempt < 20 && ex is IOException or UnauthorizedAccessException)
            {
                Thread.Sleep(1000); // a file still held by a process that is exiting
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                throw new IOException(ex.Message + " Файл занят другой программой. Закройте окна PowerShell, где запущен Nexus.Agent.exe, и запустите установщик ещё раз.", ex);
            }
        }
    }

    private void Must(Command command)
    {
        var result = RunQuiet(command);
        if (result.Exit != 0)
        {
            throw new InvalidOperationException($"{command} → код {result.Exit}: {result.Output.Trim()}");
        }
    }

    private (int Exit, string Output) RunQuiet(Command command)
    {
        var start = new ProcessStartInfo(command.File)
        {
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true,
        };
        foreach (var arg in command.Args)
        {
            start.ArgumentList.Add(arg);
        }
        try
        {
            using var process = Process.Start(start)!;
            var stdout = process.StandardOutput.ReadToEndAsync();
            var stderr = process.StandardError.ReadToEndAsync();
            process.WaitForExit(120_000);
            var output = stdout.Result + stderr.Result;
            log.WriteLine($"> {command} → {process.ExitCode}\n{output}");
            return (process.ExitCode, output);
        }
        catch (System.ComponentModel.Win32Exception ex)
        {
            log.WriteLine($"> {command} → not started: {ex.Message}");
            return (-1, ex.Message);
        }
    }

    private void Step(string title, Action action)
    {
        ui.StepStarted(title, sameLine: true);
        log.WriteLine("== " + title);
        action();
        ui.StepDone();
    }

    private void Say(string text)
    {
        ui.Info(text);
        log.WriteLine(text);
    }

    private int Fail(SetupFailure failure, string text, int code) => InstallSteps.Fail(ui, log, failure, text, code);
}

/// <summary>
/// The Settings → Apps entry of Nexus PC and the installer copy it runs. Hive and key are parameters only so the Windows
/// tests can use a key of their own; the installer always passes HKLM and <see cref="SetupPlan.UninstallKey"/>.
/// </summary>
[SupportedOSPlatform("windows")]
internal static class UninstallRegistration
{
    /// <summary>
    /// A copy of <paramref name="self"/> as root\NexusPC-Setup.exe (skipped when this process is that copy), with the same
    /// protected access as the installed folders, put in place by rename; then the entry pointing at it. Idempotent: a
    /// rollback of a first installation removes both (<see cref="Remove"/>), a rollback of an update writes them again for
    /// the restored version.
    /// </summary>
    public static void Write(RegistryKey hive, string keyPath, string root, string version, SelfImage self, TextWriter log)
    {
        var copy = SetupPlan.InstalledSetupExe(root);
        if (!IsSelf(self.Path, copy))
        {
            var fs = new WindowsInstallFileSystem();
            var temp = copy + ".new";
            fs.CheckObject(copy); // B-3: never write through a link or into a file someone else owns
            fs.CheckObject(temp);
            File.Delete(temp);
            // S-2: content from the held handle (the exe cannot be renamed or replaced while it is held), never by path.
            byte[] expected;
            using (var target = new FileStream(temp, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None))
            {
                expected = self.CopyTo(target);
                target.Flush(flushToDisk: true);
                target.Position = 0;
                if (!System.Security.Cryptography.SHA256.HashData(target).AsSpan().SequenceEqual(expected))
                {
                    throw new IOException("installer copy differs from the running installer: " + temp);
                }
            }
            new FileInfo(temp).SetAccessControl(InstalledFileSecurity());
            File.Move(temp, copy, overwrite: true);
        }
        using var key = hive.CreateSubKey(keyPath, writable: true);
        foreach (var value in SetupPlan.UninstallEntry(root, version))
        {
            if (value.Value is int number)
            {
                key.SetValue(value.Name, number, RegistryValueKind.DWord);
            }
            else
            {
                key.SetValue(value.Name, (string)value.Value, RegistryValueKind.String);
            }
        }
        log.WriteLine($"Uninstall entry written: {keyPath} ({version}), installer copy {copy}");
    }

    /// <summary>The entry, then the installer copy (unless this process is that copy: the uninstall removes it at restart).</summary>
    public static void Remove(RegistryKey hive, string keyPath, string root, string? self, TextWriter log)
    {
        hive.DeleteSubKeyTree(keyPath, throwOnMissingSubKey: false);
        var copy = SetupPlan.InstalledSetupExe(root);
        if (File.Exists(copy) && (self is null || !IsSelf(self, copy)))
        {
            File.Delete(copy);
        }
        log.WriteLine("Uninstall entry removed: " + keyPath);
    }

    private static bool IsSelf(string self, string copy) => string.Equals(Path.GetFullPath(self), Path.GetFullPath(copy), StringComparison.OrdinalIgnoreCase);

    /// <summary>The access <see cref="WindowsInstallFileSystem.ProtectInstalled"/> gives the installed folders, for one file.</summary>
    internal static FileSecurity InstalledFileSecurity()
    {
        var security = new FileSecurity();
        security.SetOwner(new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null));
        security.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
        security.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null), FileSystemRights.FullControl, AccessControlType.Allow));
        security.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null), FileSystemRights.FullControl, AccessControlType.Allow));
        security.AddAccessRule(new FileSystemAccessRule(new SecurityIdentifier(WellKnownSidType.BuiltinUsersSid, null), FileSystemRights.ReadAndExecute, AccessControlType.Allow));
        return security;
    }
}
