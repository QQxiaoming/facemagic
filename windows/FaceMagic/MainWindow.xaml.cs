using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Storage;
using Windows.Storage.Pickers;
using WinRT.Interop;

namespace FaceMagic;

public sealed partial class MainWindow : Window
{
    private static readonly string[] ModelNames =
    [
        "yoloface_8n.onnx", "2dfan4.onnx", "arcface_w600k_r50.onnx",
        "inswapper_128_fp16.onnx", "gfpgan_1.4.onnx"
    ];

    private readonly string appData = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "FaceMagic");
    private string modelDirectory;
    private string? sourcePath;
    private string? targetPath;
    private string? resultPath;
    private string? tempDirectory;
    private bool targetIsVideo;
    private bool resultIsVideo;
    private bool cancellationRequested;
    private bool saving;
    private bool closed;
    private Process? process;

    public MainWindow()
    {
        InitializeComponent();
        Title = "FaceMagic";
        SystemBackdrop = new MicaBackdrop();
        AppWindow.Resize(new Windows.Graphics.SizeInt32(1240, 900));
        SetupVideoPreview(TargetVideo);
        SetupVideoPreview(ResultVideo);
        modelDirectory = Path.Combine(appData, "Models");
        try
        {
            Directory.CreateDirectory(modelDirectory);
            string settings = Path.Combine(appData, "settings.json");
            if (File.Exists(settings))
            {
                string? saved = JsonSerializer.Deserialize<string>(File.ReadAllText(settings));
                if (!string.IsNullOrWhiteSpace(saved)) modelDirectory = saved;
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            Status.Text = $"无法读取模型设置：{ex.Message}";
        }
        UpdateModels();
        Closed += OnClosed;
    }

    private void Workspace_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        bool wide = e.NewSize.Width >= 860;
        Workspace.ColumnDefinitions[0].Width = new GridLength(wide ? 300 : 0);
        Grid.SetColumn(ConsoleCard, wide ? 0 : 1);
        Grid.SetRow(ConsoleCard, 0);
        Grid.SetRow(MediaArea, wide ? 0 : 1);
    }

    private void InputGrid_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        bool wide = e.NewSize.Width >= 610;
        InputGrid.ColumnDefinitions[0].Width = wide ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
        Grid.SetColumn(SourceCard, wide ? 0 : 1);
        Grid.SetRow(TargetCard, wide ? 0 : 1);
    }

    private void SetupVideoPreview(MediaPlayerElement element)
    {
        var player = new MediaPlayer();
        player.MediaFailed += (_, error) => DispatcherQueue.TryEnqueue(() =>
        {
            if (!closed) Status.Text = $"视频预览失败：{error.ErrorMessage}";
        });
        element.SetMediaPlayer(player);
    }

    private BitmapImage ImageFromFile(string path)
    {
        var image = new BitmapImage();
        image.ImageFailed += (_, error) => Status.Text = $"图片预览失败：{error.ErrorMessage}";
        image.UriSource = new Uri(path);
        return image;
    }

    private void UpdateModels()
    {
        ModelPath.Text = modelDirectory;
        string? missing = ModelNames.FirstOrDefault(name => !File.Exists(Path.Combine(modelDirectory, name)));
        ModelStatus.Text = missing is null ? "模型文件已就绪" : $"缺少模型：{missing}";
    }

    private async void ChooseModels_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var picker = new FolderPicker();
            picker.FileTypeFilter.Add("*");
            InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(this));
            StorageFolder folder = await picker.PickSingleFolderAsync();
            if (folder is null) return;
            Directory.CreateDirectory(appData);
            await File.WriteAllTextAsync(Path.Combine(appData, "settings.json"),
                                         JsonSerializer.Serialize(folder.Path));
            modelDirectory = folder.Path;
            UpdateModels();
            Status.Text = "已更新模型文件夹。";
        }
        catch (Exception ex)
        {
            Status.Text = $"无法选择或保存模型文件夹：{ex.Message}";
        }
    }

    private void RefreshModels_Click(object sender, RoutedEventArgs e) => UpdateModels();

    private async Task<StorageFile?> PickFileAsync(bool video)
    {
        var picker = new FileOpenPicker();
        foreach (string extension in video
                     ? new[] { ".mp4", ".mov", ".mkv", ".avi", ".m4v" }
                     : new[] { ".jpg", ".jpeg", ".png", ".bmp", ".webp" })
            picker.FileTypeFilter.Add(extension);
        InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(this));
        return await picker.PickSingleFileAsync();
    }

    private async void ChooseSource_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            StorageFile? file = await PickFileAsync(false);
            if (file is null) return;
            if (!ClearResult()) return;
            sourcePath = file.Path;
            SourceLabel.Text = file.Name;
            SourcePreview.Source = ImageFromFile(file.Path);
            Status.Text = "源照片已选择。";
        }
        catch (Exception ex) { Status.Text = $"无法选择源照片：{ex.Message}"; }
    }

    private async void ChooseTargetImage_Click(object sender, RoutedEventArgs e) => await ChooseTargetAsync(false);
    private async void ChooseTargetVideo_Click(object sender, RoutedEventArgs e) => await ChooseTargetAsync(true);

    private async Task ChooseTargetAsync(bool video)
    {
        try
        {
            StorageFile? file = await PickFileAsync(video);
            if (file is null) return;
            if (!ClearResult()) return;
            targetPath = file.Path;
            targetIsVideo = video;
            TargetLabel.Text = file.Name;
            TargetVideo.Source = video ? MediaSource.CreateFromStorageFile(file) : null;
            TargetVideo.Visibility = video ? Visibility.Visible : Visibility.Collapsed;
            TargetPreview.Source = video ? null : ImageFromFile(file.Path);
            Status.Text = "目标媒体已选择。";
        }
        catch (Exception ex) { Status.Text = $"无法选择目标媒体：{ex.Message}"; }
    }

    private void SetBusy(bool busy)
    {
        StartButton.IsEnabled = !busy;
        CancelButton.IsEnabled = busy && process is not null;
        ChooseModelsButton.IsEnabled = !busy;
        RefreshModelsButton.IsEnabled = !busy;
        SourceButton.IsEnabled = !busy;
        TargetImageButton.IsEnabled = !busy;
        TargetVideoButton.IsEnabled = !busy;
        SaveButton.IsEnabled = !busy && resultPath is not null;
    }

    private async void Start_Click(object sender, RoutedEventArgs e)
    {
        if (process is not null || saving) return;
        if (sourcePath is null || targetPath is null)
        {
            Status.Text = "请选择源人脸照片和目标媒体。";
            return;
        }
        string? missing = ModelNames.FirstOrDefault(name => !File.Exists(Path.Combine(modelDirectory, name)));
        if (missing is not null)
        {
            UpdateModels();
            Status.Text = $"请先准备模型：{missing}";
            return;
        }

        if (!ClearResult()) return;
        TargetVideo.MediaPlayer?.Pause();
        cancellationRequested = false;
        string backend = Path.Combine(AppContext.BaseDirectory, "FaceMagicBackend.exe");
        try
        {
            if (!File.Exists(backend)) throw new FileNotFoundException("未找到原生处理程序。", backend);
            tempDirectory = Path.Combine(Path.GetTempPath(), "FaceMagic", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(tempDirectory);
            string output = Path.Combine(tempDirectory, targetIsVideo ? "result.mp4" : "result.png");
            var info = new ProcessStartInfo(backend)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8
            };
            foreach (string arg in new[] { targetIsVideo ? "video" : "image", modelDirectory, sourcePath, targetPath, output })
                info.ArgumentList.Add(arg);
            process = new Process { StartInfo = info };
            if (!process.Start()) throw new InvalidOperationException("无法启动处理程序。");
            SetBusy(true);
            Progress.Value = 0;
            Status.Text = "正在准备处理…";
            Process running = process;
            Task outputTask = ReadProgressAsync(running);
            Task<string> errorsTask = running.StandardError.ReadToEndAsync();
            await running.WaitForExitAsync();
            await outputTask;
            string errors = await errorsTask;
            if (closed) return;
            if (cancellationRequested)
            {
                Status.Text = "处理已停止。";
                DeleteTemp();
            }
            else if (running.ExitCode != 0 || !File.Exists(output))
            {
                Status.Text = $"处理失败：{(string.IsNullOrWhiteSpace(errors) ? $"退出码 {running.ExitCode}" : errors.Trim())}";
                DeleteTemp();
            }
            else
            {
                resultIsVideo = targetIsVideo;
                if (resultIsVideo)
                {
                    StorageFile file = await StorageFile.GetFileFromPathAsync(output);
                    ResultVideo.Source = MediaSource.CreateFromStorageFile(file);
                    ResultVideo.Visibility = Visibility.Visible;
                }
                else ResultPreview.Source = ImageFromFile(output);
                resultPath = output;
                Progress.Value = 100;
                Status.Text = "处理完成，可以预览或保存结果。";
            }
        }
        catch (Exception ex)
        {
            if (!closed) Status.Text = $"处理失败：{ex.Message}";
            resultPath = null;
            ResultVideo.Source = null;
            ResultVideo.Visibility = Visibility.Collapsed;
            ResultPreview.Source = null;
            DeleteTemp();
        }
        finally
        {
            process?.Dispose();
            process = null;
            if (!closed) SetBusy(false);
        }
    }

    private async Task ReadProgressAsync(Process running)
    {
        while (await running.StandardOutput.ReadLineAsync() is { } line)
        {
            string[] parts = line.Split('\t', 3);
            if (parts.Length != 3 || parts[0] != "FM_PROGRESS" ||
                !int.TryParse(parts[1], NumberStyles.Integer, CultureInfo.InvariantCulture, out int value)) continue;
            DispatcherQueue.TryEnqueue(() =>
            {
                if (!closed && ReferenceEquals(process, running) && !cancellationRequested)
                {
                    Progress.Value = Math.Clamp(value, 0, 100);
                    Status.Text = parts[2];
                }
            });
        }
    }

    private void Cancel_Click(object sender, RoutedEventArgs e)
    {
        if (process is null) return;
        try
        {
            process.Kill(entireProcessTree: true);
            cancellationRequested = true;
            CancelButton.IsEnabled = false;
            Status.Text = "正在停止处理…";
        }
        catch (InvalidOperationException) { Status.Text = "处理已结束，正在读取结果。"; }
        catch (Win32Exception ex) { Status.Text = $"无法停止处理：{ex.Message}"; }
    }

    private async void Save_Click(object sender, RoutedEventArgs e)
    {
        if (resultPath is not { } path || saving || process is not null) return;
        saving = true;
        SetBusy(true);
        try
        {
            var picker = new FileSavePicker { SuggestedFileName = "FaceMagic-result" };
            picker.FileTypeChoices.Add(resultIsVideo ? "MP4 视频" : "PNG 图片",
                                       new List<string> { resultIsVideo ? ".mp4" : ".png" });
            InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(this));
            StorageFile destination = await picker.PickSaveFileAsync();
            if (destination is null) return;
            if (sourcePath is null || targetPath is null)
                throw new InvalidOperationException("无法检查输入文件，请重新选择输入文件。");
            if (FileIdentity.IsSameFile(destination.Path, sourcePath) ||
                FileIdentity.IsSameFile(destination.Path, targetPath))
                throw new InvalidOperationException("不能覆盖输入文件，请选择其他文件名。");
            StorageFile result = await StorageFile.GetFileFromPathAsync(path);
            await result.CopyAndReplaceAsync(destination);
            Status.Text = $"已保存：{destination.Path}";
        }
        catch (Exception ex) { Status.Text = $"保存失败：{ex.Message}"; }
        finally
        {
            saving = false;
            if (closed) DeleteTemp();
            else SetBusy(false);
        }
    }

    private bool ClearResult()
    {
        if (saving) return false;
        ResultVideo.Source = null;
        ResultVideo.Visibility = Visibility.Collapsed;
        ResultPreview.Source = null;
        resultPath = null;
        SaveButton.IsEnabled = false;
        return DeleteTemp();
    }

    private bool DeleteTemp()
    {
        if (saving) return false;
        if (tempDirectory is null) return true;
        try
        {
            Directory.Delete(tempDirectory, true);
            tempDirectory = null;
            return true;
        }
        catch (DirectoryNotFoundException) { tempDirectory = null; return true; }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            if (!closed) Status.Text = $"无法清理临时文件 {tempDirectory}：{ex.Message}";
            else Debug.WriteLine($"无法清理临时文件 {tempDirectory}：{ex.Message}");
            return false;
        }
    }

    private void OnClosed(object sender, WindowEventArgs args)
    {
        closed = true;
        TargetVideo.Source = null;
        ResultVideo.Source = null;
        TargetVideo.MediaPlayer?.Dispose();
        ResultVideo.MediaPlayer?.Dispose();
        try
        {
            if (process is { HasExited: false })
            {
                process.Kill(entireProcessTree: true);
                process.WaitForExit();
            }
            DeleteTemp();
        }
        catch (Exception ex) when (ex is Win32Exception or InvalidOperationException)
        {
            Debug.WriteLine($"关闭处理程序失败：{ex.Message}");
        }
    }
}
