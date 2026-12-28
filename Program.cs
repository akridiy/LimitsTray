using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Text.Json;

sealed class Tip : Form
{
    public Snapshot? Codex, Anti;
    public readonly Settings Options = Settings.Load();
    public ResetNews? News;
    public bool NewsFailed;
    Rectangle source;
    public static void OpenSource()
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(ResetNews.Site) { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception) { MessageBox.Show(ResetNews.Site, "LimitsTray"); }
    }
    Snapshot? filtered;
    public bool Offline, Loading = true;
    const int WidthDip = 414;
    public Tip()
    {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        DoubleBuffered = true;
        BackColor = Color.FromArgb(43, 46, 45);
        AutoScaleMode = AutoScaleMode.None;
        MouseMove += (_, e) => Cursor = source.Contains(e.Location) ? Cursors.Hand : Cursors.Default;
        MouseClick += (_, e) => { if (e.Button == MouseButtons.Left && source.Contains(e.Location)) OpenSource(); };
        ResizeTip();
    }
    protected override bool ShowWithoutActivation => true;
    protected override CreateParams CreateParams
    {
        get { var p = base.CreateParams; p.ExStyle |= 0x08000000 | 0x80; return p; }
    }
    public void ResizeTip()
    {
        filtered = Anti == null ? null : Anti with { Rows = Anti.Rows.Where(Options.Show).ToArray() };
        int count = Math.Max(1, Codex?.Rows.Length ?? 0) + (filtered?.Rows.Length ?? 1);
        int padding = filtered?.Rows.Length == 0 ? 46 : 90;
        float scale = DeviceDpi / 96f;
        int height = padding + count * 32;
        source = Rectangle.Empty;
        if (Options.ResetNews)
        {
            source = Rectangle.Round(new RectangleF(267 * scale, (height + 14) * scale, 133 * scale, 30 * scale));
            height += News == null ? 76 : 140;
        }
        ClientSize = Size.Round(new SizeF(WidthDip * scale, height * scale));
        int radius = (int)(16 * scale);
        using var shape = new GraphicsPath();
        shape.AddRoundedRectangle(ClientRectangle, new Size(radius, radius));
        Region = new Region(shape);
        Invalidate();
    }
    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.ScaleTransform(DeviceDpi / 96f, DeviceDpi / 96f);
        using var font = new Font("Segoe UI", 14, FontStyle.Regular, GraphicsUnit.Pixel);
        using var bold = new Font("Segoe UI Semibold", 15, FontStyle.Regular, GraphicsUnit.Pixel);
        using var white = new SolidBrush(Color.FromArgb(246, 247, 246));
        using var muted = new SolidBrush(Color.FromArgb(193, 201, 198));
        using var low = new SolidBrush(Color.FromArgb(255, 199, 126));
        using var format = new StringFormat
        {
            LineAlignment = StringAlignment.Center,
            FormatFlags = StringFormatFlags.NoWrap,
            Trimming = StringTrimming.EllipsisCharacter
        };
        int y = 8;
        var now = DateTimeOffset.Now;
        void Write(string text, int x, int w, Brush brush, bool strong = false, bool right = false)
        {
            format.Alignment = right ? StringAlignment.Far : StringAlignment.Near;
            g.DrawString(text, strong ? bold : font, brush, new RectangleF(x, y, w, 30), format);
        }
        void Section(string title, Snapshot? data, bool offline)
        {
            Write(title, 14, 140, white, true);
            if (data != null) Write($"{(offline ? "Кэш" : "Данные")} {data.At.LocalDateTime:dd.MM HH:mm}     Сброс через", 140, 260, muted, false, true);
            y += 30;
            if (data == null)
            {
                Write(Loading ? "Обновление…" : title == "Codex" ? "Нет данных в сеансах Codex" : "Откройте Antigravity для обновления", 14, 385, muted);
                y += 32;
                return;
            }
            foreach (var r in data.Rows)
            {
                Write(r.Name, 14, 151, white);
                Write(r.Reset <= now ? "—" : r.Percent, 165, 52, r.Left < 20 ? low : white, true, true);
                Write(r.When(now), 220, 180, muted, false, true);
                y += 32;
            }
        }
        Section("Codex", Codex, false);
        using var pen = new Pen(Color.FromArgb(74, 79, 77));
        if (filtered?.Rows.Length != 0)
        {
            g.DrawLine(pen, 16, y + 7, 398, y + 7);
            y += 14;
            Section("Antigravity", filtered, Offline);
        }
        if (!Options.ResetNews) return;
        g.DrawLine(pen, 16, y + 7, 398, y + 7);
        y += 14;
        Write("Бонусные сбросы Codex", 14, 250, white, true);
        using var link = new SolidBrush(Color.FromArgb(147, 222, 209));
        using var underline = new Font(font, FontStyle.Underline);
        format.Alignment = StringAlignment.Far;
        g.DrawString("codex-reset.com", underline, link, new RectangleF(267, y, 133, 30), format);
        y += 30;
        if (News is not { } news)
        {
            Write(NewsFailed ? "Источник недоступен" : "Загрузка прогноза…", 14, 386, muted);
            return;
        }
        bool stale = NewsFailed || !news.Fresh(now);
        Write(stale ? "Кэш" : news.Active(now) ? "Возможный сброс" : "Анонсы", 14, 151, muted);
        Write(stale ? $"Данные за {news.Updated.LocalDateTime:dd.MM HH:mm}" : news.Schedule(now),
            165, 235, stale || news.Active(now) ? low : white, false, true);
        y += 32;
        Write("Прогноз", 14, 140, muted);
        Write(stale ? "Нет свежих данных" : $"24 ч   {news.Day}%      ·      48 ч   {news.TwoDays}%",
            140, 260, white, true, true);
        y += 32;
        Write("Последний сброс", 14, 210, muted);
        Write(news.Last?.LocalDateTime.ToString("dd.MM HH:mm") ?? "Нет данных", 220, 180, white, false, true);
    }
}

static class Program
{
    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr handle);
    static Icon Ring(Snapshot? data)
    {
        using var bmp = new Bitmap(64, 64);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        bool dark = Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "SystemUsesLightTheme", 0) is not 1;
        var color = dark ? Color.FromArgb(195, 201, 199) : Color.FromArgb(57, 65, 63);
        using var track = new Pen(Color.FromArgb(75, color), 4.6f);
        using var arc = new Pen(color, 4.6f);
        using var diamond = new SolidBrush(Color.FromArgb(110, color));
        track.StartCap = track.EndCap = arc.StartCap = arc.EndCap = LineCap.Round;
        void Draw(int i, int start, int sweep)
        {
            g.DrawArc(track, 5, 5, 54, 54, start, sweep);
            var row = data?.Rows.ElementAtOrDefault(i);
            if (row?.Left is double left && left > 0 && !(row.Reset <= DateTimeOffset.Now))
                g.DrawArc(arc, 5, 5, 54, 54, start, (float)(sweep * left / 100));
        }
        Draw(0, 222, 96);
        Draw(1, 191, -202);
        g.FillPolygon(diamond, new Point[] { new(32, 19), new(45, 32), new(32, 45), new(19, 32) });
        IntPtr handle = bmp.GetHicon();
        try { using var tmp = Icon.FromHandle(handle); return (Icon)tmp.Clone(); }
        finally { DestroyIcon(handle); }
    }

    static async Task Refresh(Tip tip)
    {
        try { tip.Codex = await Task.Run(Sources.Codex) ?? tip.Codex; } catch { }
        try
        {
            var next = await Task.Run(Sources.Antigravity);
            tip.Offline = next == null;
            if (next != null)
            {
                tip.Anti = next;
                Directory.CreateDirectory(Path.GetDirectoryName(Sources.Cache)!);
                File.WriteAllText(Sources.Cache, JsonSerializer.Serialize(next));
            }
            else if (tip.Anti == null && File.Exists(Sources.Cache))
                tip.Anti = JsonSerializer.Deserialize<Snapshot>(File.ReadAllText(Sources.Cache));
        }
        catch { tip.Offline = true; }
        tip.Loading = false;
        tip.ResizeTip();
    }
    [STAThread]
    static void Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        if (args.Contains("--check-resets"))
        {
            using var previewTip = new Tip { Options = { ResetNews = true } };
            try { previewTip.News = ResetNews.Fetch(default).GetAwaiter().GetResult(); }
            catch (Exception) { previewTip.NewsFailed = true; Environment.ExitCode = 1; }
            previewTip.Loading = false;
            previewTip.ResizeTip();
            using var image = new Bitmap(previewTip.Width, previewTip.Height);
            previewTip.DrawToBitmap(image, previewTip.ClientRectangle);
            image.Save("resets.png");
            return;
        }
        using var mutex = new Mutex(true, @"Local\LimitsTray.App", out var first);
        if (!first && args.Length == 0) return;
        if (args.Contains("--test")) { Check.Run(); return; }
        using var tip = new Tip();
        if (args.Contains("--check"))
        {
            Check.Run();
            var job = Refresh(tip);
            while (!job.IsCompleted) { Application.DoEvents(); Thread.Sleep(10); }
            job.GetAwaiter().GetResult();
            using var preview = new Bitmap(tip.Width, tip.Height);
            tip.DrawToBitmap(preview, tip.ClientRectangle);
            preview.Save("preview.png");
            using var icon = Ring(tip.Codex);
            using var png = icon.ToBitmap();
            png.Save("ring.png");
            return;
        }
        using var menu = new ContextMenuStrip();
        using var tray = new NotifyIcon { Icon = Ring(null), ContextMenuStrip = menu, Visible = true };
        using var poll = new System.Windows.Forms.Timer { Interval = 30000 };
        using var hide = new System.Windows.Forms.Timer { Interval = 100 };
        Point anchor = default;
        bool refreshing = false;
        async void Update(object? sender, EventArgs e)
        {
            if (refreshing) return;
            refreshing = true;
            poll.Stop();
            try
            {
                await Refresh(tip);
                if (tip.Visible) PositionTip();
                var old = tray.Icon;
                tray.Icon = Ring(tip.Codex);
                old?.Dispose();
            }
            finally
            {
                refreshing = false;
                poll.Start();
            }
        }
        var settings = new ToolStripMenuItem("Настройки");
        menu.Items.Add(settings);
        var startup = new ToolStripMenuItem("Запускать вместе с Windows");
        settings.DropDownItems.Add(startup);
        startup.Click += (_, _) => Settings.UpdateStartup(startup, true);
        var options = tip.Options;
        using var newsTimer = new System.Windows.Forms.Timer { Interval = 30000 };
        CancellationTokenSource? pending = null;
        async void CheckNews(object? sender, EventArgs e)
        {
            if (!options.ResetNews || pending != null || DateTimeOffset.UtcNow < ResetNews.NextCheck) return;
            using var request = new CancellationTokenSource();
            pending = request;
            try
            {
                var next = await ResetNews.Fetch(request.Token);
                if (request.IsCancellationRequested) return;
                string? notice = next.Notification(tip.News, DateTimeOffset.Now);
                tip.News = next;
                tip.NewsFailed = false;
                if (notice != null)
                    tray.ShowBalloonTip(10000, "Codex · codex-reset.com", notice, ToolTipIcon.Info);
            }
            catch (Exception)
            {
                if (request.IsCancellationRequested) return;
                tip.NewsFailed = true;
            }
            finally { pending = null; }
            tip.ResizeTip();
            if (tip.Visible) PositionTip();
        }
        newsTimer.Tick += CheckNews;
        tray.BalloonTipClicked += (_, _) => Tip.OpenSource();
        var news = new ToolStripMenuItem("Сбросы Codex и уведомления (codex-reset.com)")
            { CheckOnClick = true, Checked = options.ResetNews };
        news.Click += (_, _) =>
        {
            options.ResetNews = news.Checked;
            options.Save();
            newsTimer.Enabled = options.ResetNews;
            if (!options.ResetNews)
            {
                if (pending != null) tip.NewsFailed = true;
                pending?.Cancel();
            }
            else CheckNews(null, EventArgs.Empty);
            tip.ResizeTip();
        };
        settings.DropDownItems.Add(news);
        var empty = new ToolStripMenuItem("Скрывать модели без данных")
            { Checked = options.HideEmpty, CheckOnClick = true };
        empty.Click += (_, _) =>
        {
            options.HideEmpty = empty.Checked;
            options.Save();
            tip.ResizeTip();
        };
        settings.DropDownItems.Add(empty);
        settings.DropDownItems.Add(new ToolStripSeparator());
        settings.DropDownItems.Add(new ToolStripMenuItem("Лимиты Antigravity") { Enabled = false });
        settings.DropDownOpening += (_, _) =>
        {
            Settings.UpdateStartup(startup, false);
            var items = settings.DropDownItems;
            while (items.Count > 5) items[5].Dispose();
            foreach (var row in tip.Anti?.Rows ?? [])
            {
                var item = new ToolStripMenuItem(row.Name.Replace("&", "&&"))
                    { Checked = !options.Hidden.Contains(row.Name), CheckOnClick = true };
                item.Click += (_, _) =>
                {
                    if (item.Checked) options.Hidden.Remove(row.Name);
                    else options.Hidden.Add(row.Name);
                    options.Save();
                    tip.ResizeTip();
                };
                items.Add(item);
            }
        };
        menu.Items.Add("Выход", null, (_, _) => Application.Exit());
        menu.Opening += (_, _) => tip.Hide();
        void PositionTip()
        {
            var bounds = Screen.FromPoint(anchor).Bounds;
            int gap = tip.DeviceDpi / 4;
            tip.Location = new Point(Math.Clamp(anchor.X - tip.Width / 2, bounds.Left, Math.Max(bounds.Left, bounds.Right - tip.Width)),
                anchor.Y - tip.Height - gap >= bounds.Top ? anchor.Y - tip.Height - gap : anchor.Y + gap);
        }
        tray.MouseMove += (_, _) =>
        {
            if (menu.Visible) return;
            anchor = Cursor.Position;
            if (tip.Visible) return;
            _ = tip.Handle;
            tip.Location = anchor;
            tip.ResizeTip();
            PositionTip();
            tip.Show();
            hide.Start();
            Update(tray, EventArgs.Empty);
        };
        int outside = 0;
        hide.Tick += (_, _) =>
        {
            var p = Cursor.Position;
            bool nearIcon = Math.Abs(p.X - anchor.X) <= tip.DeviceDpi / 7 && Math.Abs(p.Y - anchor.Y) <= tip.DeviceDpi / 7;
            if (nearIcon || (options.ResetNews && tip.Bounds.Contains(p))) outside = 0;
            else if (!options.ResetNews || ++outside >= 4)
            {
                outside = 0;
                hide.Stop(); tip.Hide();
            }
        };
        poll.Tick += Update;
        Update(null, EventArgs.Empty);
        newsTimer.Enabled = options.ResetNews;
        CheckNews(null, EventArgs.Empty);
        Application.Run();
        pending?.Cancel();
        tray.Visible = false;
        tray.Icon?.Dispose();
    }
}
