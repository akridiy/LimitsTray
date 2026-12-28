using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Text.Json;

sealed class Tip : Form
{
    public Snapshot? Codex, Anti;
    public readonly Settings Options = Settings.Load();
    public readonly BurnStore History = BurnStore.Load();
    public ResetNews? News;
    public bool NewsFailed;
    Rectangle source;
    public static void OpenSource()
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(ResetNews.Site) { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception) { MessageBox.Show(ResetNews.Site, "LimitsTray"); }
    }
    Snapshot? filtered;
    public bool Offline, CodexLiveFailed, CodexAuthBlocked, Loading = true;
    const int WidthDip = 414;
    public Tip()
    {
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        DoubleBuffered = true;
        BackColor = Color.FromArgb(30, 33, 32);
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
    const int OuterPad = 10, CardGap = 10, CardPadX = 14, BaseRowHeight = 38, ForecastExtraHeight = 34;
    int RowHeight(Limit r) => BaseRowHeight + (Options.ShowForecast && r.Left != null ? ForecastExtraHeight : 0);
    int QuotaCardHeight(Snapshot? data) => data == null ? 70 : 66 + data.Rows.Sum(RowHeight);
    int NewsCardHeight => News == null ? 72 : 132;
    public void ResizeTip()
    {
        filtered = Anti == null ? null : Anti with { Rows = Anti.Rows.Where(Options.Show).ToArray() };
        float scale = DeviceDpi / 96f;
        int height = OuterPad + QuotaCardHeight(Codex);
        if (filtered?.Rows.Length != 0)
            height += CardGap + QuotaCardHeight(filtered);
        source = Rectangle.Empty;
        if (Options.ResetNews)
        {
            height += CardGap;
            source = Rectangle.Round(new RectangleF(262 * scale, (height + 8) * scale, 132 * scale, 26 * scale));
            height += NewsCardHeight;
        }
        height += OuterPad;
        ClientSize = Size.Round(new SizeF(WidthDip * scale, height * scale));
        int radius = (int)(14 * scale);
        using var shape = new GraphicsPath();
        shape.AddRoundedRectangle(ClientRectangle, new Size(radius, radius));
        Region = new Region(shape);
        Invalidate();
    }
    public static bool IsDarkTheme(string? mode = null) => mode != "light";
    protected override void OnPaint(PaintEventArgs e)
    {
        bool dark = IsDarkTheme(Options.Theme);
        BackColor = dark ? Color.FromArgb(11, 12, 14) : Color.FromArgb(242, 243, 245);
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
        g.Clear(BackColor);
        g.ScaleTransform(DeviceDpi / 96f, DeviceDpi / 96f);

        using var font = new Font("Segoe UI", 13.5f, FontStyle.Regular, GraphicsUnit.Pixel);
        using var smallFont = new Font("Segoe UI", 12f, FontStyle.Regular, GraphicsUnit.Pixel);
        using var metaFont = new Font("Segoe UI", 11.5f, FontStyle.Regular, GraphicsUnit.Pixel);
        using var colFont = new Font("Segoe UI", 10.5f, FontStyle.Regular, GraphicsUnit.Pixel);
        using var titleFont = new Font("Segoe UI Semibold", 14.5f, FontStyle.Regular, GraphicsUnit.Pixel);
        using var bold = new Font("Segoe UI Semibold", 13.5f, FontStyle.Regular, GraphicsUnit.Pixel);
        using var linkFont = new Font("Segoe UI", 12f, FontStyle.Underline, GraphicsUnit.Pixel);

        using var cardBrush = new SolidBrush(dark ? Color.FromArgb(20, 21, 23) : Color.FromArgb(255, 255, 255));
        using var cardBorder = new Pen(dark ? Color.FromArgb(38, 40, 44) : Color.FromArgb(220, 223, 228), 1f);
        using var innerLine = new Pen(dark ? Color.FromArgb(35, 37, 41) : Color.FromArgb(230, 232, 236), 1f);
        using var trackBrush = new SolidBrush(dark ? Color.FromArgb(35, 37, 41) : Color.FromArgb(230, 232, 236));
        using var okBarBrush = new SolidBrush(dark ? Color.FromArgb(123, 215, 200) : Color.FromArgb(24, 134, 118));
        using var lowBarBrush = new SolidBrush(dark ? Color.FromArgb(245, 185, 113) : Color.FromArgb(201, 110, 12));

        using var white = new SolidBrush(dark ? Color.FromArgb(242, 243, 245) : Color.FromArgb(18, 20, 23));
        using var softWhite = new SolidBrush(dark ? Color.FromArgb(210, 213, 218) : Color.FromArgb(46, 50, 56));
        using var muted = new SolidBrush(dark ? Color.FromArgb(142, 146, 153) : Color.FromArgb(95, 100, 108));
        using var dim = new SolidBrush(dark ? Color.FromArgb(104, 108, 115) : Color.FromArgb(120, 125, 133));
        using var low = new SolidBrush(dark ? Color.FromArgb(245, 185, 113) : Color.FromArgb(181, 94, 4));
        using var link = new SolidBrush(dark ? Color.FromArgb(123, 215, 200) : Color.FromArgb(16, 112, 99));
        using var okDot = new SolidBrush(dark ? Color.FromArgb(118, 214, 152) : Color.FromArgb(24, 134, 118));
        using var warnDot = new SolidBrush(dark ? Color.FromArgb(245, 203, 92) : Color.FromArgb(181, 118, 0));
        using var critDot = new SolidBrush(dark ? Color.FromArgb(242, 119, 119) : Color.FromArgb(196, 49, 49));
        using var unkDot = new SolidBrush(dark ? Color.FromArgb(158, 166, 163) : Color.FromArgb(120, 125, 133));

        using var format = new StringFormat
        {
            LineAlignment = StringAlignment.Center,
            FormatFlags = StringFormatFlags.NoWrap,
            Trimming = StringTrimming.EllipsisCharacter
        };

        var now = DateTimeOffset.Now;
        int y = OuterPad;
        int cardW = WidthDip - OuterPad * 2;
        int leftX = OuterPad + CardPadX;
        int contentW = cardW - CardPadX * 2;

        void DrawCard(int cardY, int cardH)
        {
            using var path = new GraphicsPath();
            path.AddRoundedRectangle(new RectangleF(OuterPad, cardY, cardW, cardH), new SizeF(10, 10));
            g.FillPath(cardBrush, path);
            g.DrawPath(cardBorder, path);
        }

        void Text(string text, float x, float cy, float w, float h, Font f, Brush b, bool right = false)
        {
            format.Alignment = right ? StringAlignment.Far : StringAlignment.Near;
            g.DrawString(text, f, b, new RectangleF(x, cy, w, h), format);
        }

        void DrawBar(float bx, float by, float bw, double? percent, bool expired)
        {
            const float bh = 3.5f;
            using var track = new GraphicsPath();
            track.AddRoundedRectangle(new RectangleF(bx, by, bw, bh), new SizeF(2, 2));
            g.FillPath(trackBrush, track);
            if (expired || percent is not double p || p <= 0) return;
            float fillW = Math.Max(4f, (float)(bw * Math.Clamp(p, 0, 100) / 100.0));
            using var fill = new GraphicsPath();
            fill.AddRoundedRectangle(new RectangleF(bx, by, fillW, bh), new SizeF(2, 2));
            g.FillPath(p < 20 ? lowBarBrush : okBarBrush, fill);
        }

        void Section(string title, string sourceKey, Snapshot? data, bool offline, bool failed = false)
        {
            int cardH = QuotaCardHeight(data);
            DrawCard(y, cardH);
            int cy = y + 10;
            Text(title, leftX, cy, 150, 22, titleFont, white);
            if (data != null)
            {
                bool isLogs = data.Source == SourceKind.FallbackLogs;
                bool isCache = offline || data.Source == SourceKind.Cache;
                bool expiredAny = data.HasExpiredReset(now);
                bool stale = isLogs || isCache || failed || expiredAny || (now - data.At).TotalMinutes > 30;
                string stamp = $"{data.At.LocalDateTime:dd.MM HH:mm}";
                string badge = isLogs ? $"Логи (не live) · {stamp}"
                    : isCache ? $"Кэш · {stamp}"
                    : stale ? $"Устарело · {stamp}"
                    : data.Source == SourceKind.Live ? $"Live · {stamp}"
                    : $"Данные {stamp}";
                Text(badge, leftX + 140, cy, contentW - 140, 22, metaFont, stale ? low : dim, true);
            }
            cy += 22;

            if (data == null)
            {
                string empty = Loading ? "Обновление…"
                    : title == "Codex" && CodexAuthBlocked ? "Codex требует входа или недоступен"
                    : title == "Codex" && CodexLiveFailed ? "Нет live-данных Codex"
                    : title == "Codex" ? "Нет данных в сеансах Codex"
                    : "Откройте Antigravity для обновления";
                Text(empty, leftX, cy + 4, contentW, 24, font, muted);
                y += cardH + CardGap;
                return;
            }

            // Column headers for clear separation of percent, reset timestamp, and countdown.
            Text("Лимит", leftX, cy, 132, 18, colFont, dim);
            Text("Остаток", leftX + 136, cy, 52, 18, colFont, dim, true);
            Text("Сброс", leftX + 194, cy, 84, 18, colFont, dim, true);
            Text("Через", leftX + 284, cy, 82, 18, colFont, dim, true);
            cy += 24;

            foreach (var r in data.Rows)
            {
                bool expired = r.Reset <= now;
                bool isLow = !expired && r.Left < 20;
                Text(r.Name, leftX, cy, 132, 22, font, softWhite);
                Text(expired ? "—" : r.Percent, leftX + 136, cy, 52, 22, bold, isLow ? low : white, true);
                Text(r.ResetDate, leftX + 194, cy, 84, 22, smallFont, muted, true);
                Text(r.Countdown(now), leftX + 284, cy, 82, 22, smallFont, expired ? low : softWhite, true);
                DrawBar(leftX, cy + 26, contentW, r.Left, expired);
                if (Options.ShowForecast && r.Left != null)
                {
                    bool disconnected = offline || failed || data.Source != SourceKind.Live || data.IsStale(now);
                    var forecast = disconnected && !expired
                        ? new BurnForecast(BurnStatus.Unknown, null, null, null, null, false, null, null,
                            data.Source == SourceKind.FallbackLogs ? "Данные из логов" : "Данные устарели",
                            "Нет live-данных")
                        : History.Evaluate(sourceKey, r, now);
                    var dot = forecast.Status switch
                    {
                        BurnStatus.Ok => okDot,
                        BurnStatus.Warning => warnDot,
                        BurnStatus.Critical => critDot,
                        _ => unkDot
                    };
                    Text(forecast.Line1, leftX, cy + 33, contentW, 15, metaFont, muted);
                    g.FillEllipse(dot, leftX, cy + 53, 7, 7);
                    Text(forecast.Line2, leftX + 12, cy + 49, contentW - 12, 15, metaFont,
                        forecast.Status == BurnStatus.Critical ? critDot : softWhite);
                }
                cy += RowHeight(r);
            }
            y += cardH + CardGap;
        }

        Section("Codex", "codex", Codex, false, CodexLiveFailed);
        if (filtered?.Rows.Length != 0)
            Section("Antigravity", "antigravity", filtered, Offline);

        if (!Options.ResetNews) return;

        int newsH = NewsCardHeight;
        DrawCard(y, newsH);
        int ny = y + 10;
        Text("Бонусные сбросы Codex", leftX, ny, 230, 24, titleFont, white);
        Text("codex-reset.com", leftX + 236, ny, contentW - 236, 24, linkFont, link, true);
        ny += 24;

        if (News is not { } news)
        {
            Text(NewsFailed ? "Источник недоступен" : "Загрузка прогноза…", leftX, ny + 4, contentW, 24, font, muted);
            return;
        }

        g.DrawLine(innerLine, leftX, ny + 4, leftX + contentW, ny + 4);
        ny += 10;

        bool newsStale = NewsFailed || !news.Fresh(now);
        Text(newsStale ? "Кэш" : news.Active(now) ? "Возможный сброс" : "Анонсы", leftX, ny, 140, 26, font, muted);
        Text(newsStale ? $"Данные за {news.Updated.LocalDateTime:dd.MM HH:mm}" : news.Schedule(now),
            leftX + 144, ny, contentW - 144, 26, smallFont, newsStale || news.Active(now) ? low : softWhite, true);
        ny += 26;

        Text("Прогноз", leftX, ny, 120, 26, font, muted);
        if (newsStale)
        {
            Text("Нет свежих данных", leftX + 144, ny, contentW - 144, 26, smallFont, dim, true);
        }
        else
        {
            Text("24 ч", leftX + 168, ny, 40, 26, smallFont, dim, true);
            Text($"{news.Day}%", leftX + 210, ny, 42, 26, bold, white, true);
            g.DrawLine(innerLine, leftX + 264, ny + 7, leftX + 264, ny + 19);
            Text("48 ч", leftX + 276, ny, 40, 26, smallFont, dim, true);
            Text($"{news.TwoDays}%", leftX + 318, ny, 48, 26, bold, white, true);
        }
        ny += 26;

        Text("Последний сброс", leftX, ny, 160, 26, font, muted);
        Text(news.Last?.LocalDateTime.ToString("dd.MM HH:mm") ?? "Нет данных",
            leftX + 170, ny, contentW - 170, 26, smallFont, softWhite, true);
    }
}

static class Program
{
    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr handle);
    static Icon Ring(Snapshot? data, string? theme = null, bool stale = false)
    {
        using var bmp = new Bitmap(64, 64);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        bool dark = Tip.IsDarkTheme(theme);
        var color = dark ? Color.FromArgb(195, 201, 199) : Color.FromArgb(57, 65, 63);
        bool isStale = stale || (data != null && data.IsStale(DateTimeOffset.Now));
        using var track = new Pen(Color.FromArgb(75, color), 4.6f);
        using var arc = new Pen(isStale ? Color.FromArgb(95, color) : color, 4.6f);
        using var diamond = new SolidBrush(Color.FromArgb(isStale ? 65 : 110, color));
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

    public static async Task Refresh(Tip tip, RefreshCoordinator? coordinator = null, bool fromHover = false)
    {
        var nowUtc = DateTimeOffset.UtcNow;
        bool tryLive = coordinator == null || coordinator.ShouldAttemptLive(nowUtc, fromHover);
        if (tryLive)
        {
            coordinator?.MarkLiveAttempt(nowUtc);
            try
            {
                var live = await CodexLive.ReadAsync();
                coordinator?.RecordLiveResult(live.Status, DateTimeOffset.UtcNow);
                if (live.Status == CodexFetchStatus.Ok && live.Snapshot != null)
                {
                    tip.Codex = live.Snapshot;
                    tip.CodexLiveFailed = false;
                    tip.CodexAuthBlocked = false;
                    tip.History.RecordSnapshot("codex", live.Snapshot);
                }
                else
                {
                    tip.CodexLiveFailed = true;
                    tip.CodexAuthBlocked = live.Status == CodexFetchStatus.AuthOrPolicyError;
                    if (tip.Codex == null)
                    {
                        var fallback = await Task.Run(Sources.Codex);
                        if (fallback != null)
                            tip.Codex = fallback with { Source = SourceKind.FallbackLogs };
                    }
                }
            }
            catch
            {
                coordinator?.RecordLiveResult(CodexFetchStatus.TransientError, DateTimeOffset.UtcNow);
                tip.CodexLiveFailed = true;
                if (tip.Codex == null)
                {
                    var fallback = await Task.Run(Sources.Codex);
                    if (fallback != null)
                        tip.Codex = fallback with { Source = SourceKind.FallbackLogs };
                }
            }
        }
        else if (tip.Codex == null)
        {
            try
            {
                var fallback = await Task.Run(Sources.Codex);
                if (fallback != null)
                    tip.Codex = fallback with { Source = SourceKind.FallbackLogs };
            }
            catch { }
        }
        try
        {
            var next = await Task.Run(Sources.Antigravity);
            tip.Offline = next == null;
            if (next != null)
            {
                tip.Anti = next;
                tip.History.RecordSnapshot("antigravity", next);
                Directory.CreateDirectory(Path.GetDirectoryName(Sources.Cache)!);
                File.WriteAllText(Sources.Cache, JsonSerializer.Serialize(next));
            }
            else if (tip.Anti == null && File.Exists(Sources.Cache))
            {
                var cached = JsonSerializer.Deserialize<Snapshot>(File.ReadAllText(Sources.Cache));
                if (cached != null)
                    tip.Anti = cached with { Source = SourceKind.Cache };
            }
        }
        catch { tip.Offline = true; }
        tip.History.Save();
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
        using var tray = new NotifyIcon { Icon = Ring(null, tip.Options.Theme), ContextMenuStrip = menu, Visible = true };
        using var poll = new System.Windows.Forms.Timer { Interval = 30000 };
        using var hide = new System.Windows.Forms.Timer { Interval = 100 };
        Point anchor = default;
        var coordinator = new RefreshCoordinator();
        Task? inFlightRefresh = null;
        bool deliverToVisible = false;
        async Task RunRefresh(bool fromHover)
        {
            poll.Stop();
            try
            {
                await Refresh(tip, coordinator, fromHover);
                if (tip.Visible || deliverToVisible)
                {
                    deliverToVisible = false;
                    tip.ResizeTip();
                    PositionTip();
                }
                var old = tray.Icon;
                tray.Icon = Ring(tip.Codex, tip.Options.Theme, tip.CodexLiveFailed);
                old?.Dispose();
            }
            finally
            {
                inFlightRefresh = null;
                poll.Start();
            }
        }
        void Update(object? sender, EventArgs e)
        {
            bool fromHover = sender == tray;
            if (inFlightRefresh != null)
            {
                if (fromHover) deliverToVisible = true;
                return;
            }
            inFlightRefresh = RunRefresh(fromHover);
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
        var forecastItem = new ToolStripMenuItem("Прогноз расхода квот")
            { Checked = options.ShowForecast, CheckOnClick = true };
        forecastItem.Click += (_, _) =>
        {
            options.ShowForecast = forecastItem.Checked;
            options.Save();
            tip.ResizeTip();
        };
        settings.DropDownItems.Add(forecastItem);
        var clearHistory = new ToolStripMenuItem("Очистить историю расхода");
        clearHistory.Click += (_, _) =>
        {
            tip.History.Clear();
            tip.ResizeTip();
        };
        settings.DropDownItems.Add(clearHistory);
        var empty = new ToolStripMenuItem("Скрывать модели без данных")
            { Checked = options.HideEmpty, CheckOnClick = true };
        empty.Click += (_, _) =>
        {
            options.HideEmpty = empty.Checked;
            options.Save();
            tip.ResizeTip();
        };
        settings.DropDownItems.Add(empty);
        var themeMenu = new ToolStripMenuItem("Тема");
        var themeChoices = new (string Label, string Value)[]
        {
            ("Тёмная", "dark"),
            ("Светлая", "light")
        };
        var themeItems = new List<(ToolStripMenuItem Item, string Value)>();
        foreach (var (label, value) in themeChoices)
        {
            var tItem = new ToolStripMenuItem(label) { Checked = Tip.IsDarkTheme(options.Theme) == (value == "dark") };
            tItem.Click += (_, _) =>
            {
                options.Theme = value;
                options.Save();
                foreach (var entry in themeItems) entry.Item.Checked = entry.Value == value;
                var old = tray.Icon;
                tray.Icon = Ring(tip.Codex, options.Theme, tip.CodexLiveFailed);
                old?.Dispose();
                tip.Invalidate();
            };
            themeItems.Add((tItem, value));
            themeMenu.DropDownItems.Add(tItem);
        }
        settings.DropDownItems.Add(themeMenu);
        settings.DropDownItems.Add(new ToolStripSeparator());
        settings.DropDownItems.Add(new ToolStripMenuItem("Лимиты Antigravity") { Enabled = false });
        int fixedItems = settings.DropDownItems.Count;
        settings.DropDownOpening += (_, _) =>
        {
            Settings.UpdateStartup(startup, false);
            foreach (var entry in themeItems) entry.Item.Checked = Tip.IsDarkTheme(options.Theme) == (entry.Value == "dark");
            var items = settings.DropDownItems;
            while (items.Count > fixedItems) items[fixedItems].Dispose();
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
