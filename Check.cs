using System.Text.Json.Nodes;

static class Check
{
    public static void Run()
    {
        CheckConnection().GetAwaiter().GetResult();
        CheckResetNews();
        CheckBurnRate();
        var s = Sources.ParseCodex("""
        {"type":"event_msg","timestamp":"2026-01-01T00:00:00Z","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":4,"window_minutes":300,"resets_at":1767229200},"secondary":{"used_percent":1,"window_minutes":10080}}}}
        """)!;
        if (s.Rows[0].Percent != "96%" || s.Rows[1].Percent != "99%" ||
            !s.Rows[0].When(s.At).EndsWith("1 ч 0 мин") || s.Rows[0].When(s.At.AddHours(1)) != "Ждём обновления")
            throw new Exception("Codex window");
        var rows = Sources.Models(JsonNode.Parse("""
        [{"label":"M (High)","quotaInfo":{"remainingFraction":0.2}},{"label":"M (Low)","quotaInfo":{"remainingFraction":0.2}},{"label":"N","quotaInfo":{}},{"label":"O","quotaInfo":{"resetTime":"2026-01-01T00:00:00Z"}}]
        """)!.AsArray());
        if (rows.Length != 3 || rows[0].Name != "M" || rows[0].Percent != "20%" || rows[1].Left != null || rows[2].Left != 0)
            throw new Exception("Antigravity quota");
        var options = new Settings();
        if (!rows.Where(options.Show).SequenceEqual([rows[0], rows[2]])) throw new Exception("Empty quota");
        options.HideEmpty = false;
        options.Hidden.Add("M");
        var saved = System.Text.Json.JsonSerializer.Serialize(options);
        var loaded = System.Text.Json.JsonSerializer.Deserialize<Settings>(saved)!;
        if (!rows.Where(loaded.Show).SequenceEqual([rows[1], rows[2]])) throw new Exception("Hidden model");
        Limit[] models = [new("Gemini Helium", 19, null), new("Gemini Hydrogen", 19, null), new("Claude", 60, null)];
        var groups = JsonNode.Parse("""
        [{"displayName":"Gemini Models","buckets":[{"window":"weekly","remainingFraction":0.19},{"window":"5h","remainingFraction":1},{"window":"daily","remainingFraction":0.4}]}]
        """)!.AsArray();
        var limits = Sources.Quotas(groups, models);
        if (!limits.Select(l => l.Name).SequenceEqual(["Gemini · 5 часов", "Gemini · Сутки", "Gemini · Неделя", "Claude"])
            || limits[0].Left != 100 || limits[2].Left != 19 || Sources.Quotas([], models).Length != 2)
            throw new Exception("Shared quota windows");
    }

    static void Assert(bool condition, string message)
    {
        if (!condition) throw new Exception("BurnRate: " + message);
    }

    static void CheckBurnRate()
    {
        var t0 = new DateTimeOffset(2026, 3, 1, 10, 0, 0, TimeSpan.Zero);
        var reset = t0.AddHours(4);

        // Golden case 1: 20%, -8 pp/h, 4h left -> runway 2h30m, deficit 1h30m, Red.
        var fast = new BurnStore();
        fast.Record("codex", "5 часов", 28, reset, t0.AddMinutes(-60));
        fast.Record("codex", "5 часов", 24, reset, t0.AddMinutes(-30));
        fast.Record("codex", "5 часов", 20, reset, t0);
        var f1 = fast.Evaluate("codex", new("5 часов", 20, reset), t0);
        Assert(f1.Status == BurnStatus.Critical, "golden1 status");
        Assert(f1.Icon == "🔴", "golden1 icon");
        Assert(Math.Abs((f1.RatePerHour ?? 0) - 8) < 0.01, "golden1 rate");
        Assert(Math.Abs((f1.RunwayHours ?? 0) - 2.5) < 0.01, "golden1 runway");
        Assert(f1.Line1 == "−8 п.п./ч · ~2 ч 30 мин", $"golden1 line1: {f1.Line1}");
        Assert(f1.Line2 == "На 1 ч 30 мин не хватит", $"golden1 line2: {f1.Line2}");

        // Golden case 2: 20%, -3 pp/h, 4h left -> runway 6h40m, ~8% projected, Green.
        var slow = new BurnStore();
        slow.Record("codex", "5 часов", 23, reset, t0.AddMinutes(-60));
        slow.Record("codex", "5 часов", 21.5, reset, t0.AddMinutes(-30));
        slow.Record("codex", "5 часов", 20, reset, t0);
        var f2 = slow.Evaluate("codex", new("5 часов", 20, reset), t0);
        Assert(f2.Status == BurnStatus.Ok, "golden2 status");
        Assert(f2.Icon == "🟢", "golden2 icon");
        Assert(Math.Abs((f2.RunwayHours ?? 0) - (20.0 / 3.0)) < 0.01, "golden2 runway");
        Assert(Math.Abs((f2.ProjectedPct ?? 0) - 8) < 0.05, "golden2 projected");
        Assert(f2.Line1 == "−3 п.п./ч · ~6 ч 40 мин", $"golden2 line1: {f2.Line1}");
        Assert(f2.Line2 == "К сбросу ~8%", $"golden2 line2: {f2.Line2}");

        // Golden case 3: no fresh measurements -> Gray, never promises enough.
        var empty = new BurnStore();
        var f3 = empty.Evaluate("codex", new("5 часов", 20, reset), t0);
        Assert(f3.Status == BurnStatus.Unknown && f3.Icon == "⚪", "golden3 unknown");
        Assert(!f3.Line2.Contains("Хватит", StringComparison.OrdinalIgnoreCase), "golden3 no promise");

        // Borderline yellow: 20%, -4.5 pp/h, 4h left -> ~2% projected (<5 pp).
        var warn = new BurnStore();
        warn.Record("codex", "5 часов", 24.5, reset, t0.AddMinutes(-60));
        warn.Record("codex", "5 часов", 22.25, reset, t0.AddMinutes(-30));
        warn.Record("codex", "5 часов", 20, reset, t0);
        var fw = warn.Evaluate("codex", new("5 часов", 20, reset), t0);
        Assert(fw.Status == BurnStatus.Warning && fw.Icon == "🟡", "warning boundary");

        // Zero burn: no infinity, explicit message.
        var flat = new BurnStore();
        flat.Record("codex", "5 часов", 50, reset, t0.AddMinutes(-60));
        flat.Record("codex", "5 часов", 50, reset, t0.AddMinutes(-30));
        flat.Record("codex", "5 часов", 50, reset, t0);
        var fz = flat.Evaluate("codex", new("5 часов", 50, reset), t0);
        Assert(fz.RatePerHour == 0 && fz.RunwayHours == null && fz.Line1 == "Расход не наблюдался", "zero burn");

        // Single point, duplicate timestamp, and short span (<15 min).
        var dup = new BurnStore();
        Assert(dup.Record("codex", "5 часов", 50, reset, t0), "first point");
        Assert(!dup.Record("codex", "5 часов", 49, reset, t0), "duplicate timestamp ignored");
        Assert(!dup.Record("codex", "5 часов", 49, reset, t0.AddMinutes(-1)), "older timestamp ignored");
        Assert(dup.Evaluate("codex", new("5 часов", 50, reset), t0).Status == BurnStatus.Unknown, "single point");
        dup.Record("codex", "5 часов", 49, reset, t0.AddMinutes(5));
        dup.Record("codex", "5 часов", 48, reset, t0.AddMinutes(10));
        Assert(dup.Evaluate("codex", new("5 часов", 48, reset), t0.AddMinutes(10)).Status == BurnStatus.Unknown, "span < 15m");

        // Stale data, reset <= now, reset mismatch, and zero remaining.
        Assert(fast.Evaluate("codex", new("5 часов", 20, reset.AddHours(2)), t0.AddMinutes(61)).Line1 == "Данные устарели", "stale");
        Assert(fast.Evaluate("codex", new("5 часов", 20, reset.AddHours(2)), t0).Status == BurnStatus.Unknown, "reset mismatch");
        Assert(fast.Evaluate("codex", new("5 часов", 20, t0), t0).Line1 == "Ожидается обновление", "reset due");
        Assert(fast.Evaluate("codex", new("5 часов", 0, reset), t0).Status == BurnStatus.Critical, "zero left");

        // Epoch resets: reset shift, quota increase, account switch (hashed, never raw).
        var epochStore = new BurnStore();
        var accA = BurnHistory.HashAccount("user-a@example.com");
        var accB = BurnHistory.HashAccount("user-b@example.com");
        Assert(accA != null && !accA.Contains("example.com"), "account hash hides raw");
        epochStore.Record("antigravity", "Gemini · 5 часов", 80, reset, t0.AddMinutes(-40), accA);
        epochStore.Record("antigravity", "Gemini · 5 часов", 70, reset, t0.AddMinutes(-20), accA);
        epochStore.Record("antigravity", "Gemini · 5 часов", 60, reset, t0, accA);
        long e1 = epochStore.All.First().Epoch;
        epochStore.Record("antigravity", "Gemini · 5 часов", 55, reset, t0.AddMinutes(5), accB);
        var afterSwitch = epochStore.All.First();
        Assert(afterSwitch.Epoch == e1 + 1 && afterSwitch.Points.Count == 1, "account switch resets epoch");
        epochStore.Record("antigravity", "Gemini · 5 часов", 90, reset, t0.AddMinutes(10), accB);
        Assert(afterSwitch.Epoch == e1 + 2 && afterSwitch.Points.Count == 1, "quota jump resets epoch");
        epochStore.Record("antigravity", "Gemini · 5 часов", 85, reset.AddHours(5), t0.AddMinutes(15), accB);
        Assert(afterSwitch.Epoch == e1 + 3 && afterSwitch.Points.Count == 1, "reset change resets epoch");

        // Window and model isolation.
        var iso = new BurnStore();
        iso.Record("codex", "5 часов", 28, reset, t0.AddMinutes(-60));
        iso.Record("codex", "5 часов", 24, reset, t0.AddMinutes(-30));
        iso.Record("codex", "5 часов", 20, reset, t0);
        iso.Record("antigravity", "Claude", 95, reset, t0.AddMinutes(-60));
        iso.Record("antigravity", "Claude", 94, reset, t0.AddMinutes(-30));
        iso.Record("antigravity", "Claude", 93, reset, t0);
        Assert(iso.Evaluate("codex", new("5 часов", 20, reset), t0).Status == BurnStatus.Critical, "isolation codex");
        Assert(iso.Evaluate("antigravity", new("Claude", 93, reset), t0).Status == BurnStatus.Ok, "isolation claude");
        Assert(iso.Evaluate("codex", new("Неделя", 80, t0.AddDays(5)), t0).Status == BurnStatus.Unknown, "isolation weekly empty");

        // Timezone / DST independence: same instant in different offsets records cleanly.
        var dst = new BurnStore();
        var utcBase = new DateTimeOffset(2026, 3, 29, 0, 30, 0, TimeSpan.Zero);
        dst.Record("codex", "5 часов", 40, utcBase.AddHours(4), utcBase.ToOffset(TimeSpan.FromHours(1)));
        dst.Record("codex", "5 часов", 38, utcBase.AddHours(4), utcBase.AddMinutes(30).ToOffset(TimeSpan.FromHours(2)));
        dst.Record("codex", "5 часов", 36, utcBase.AddHours(4), utcBase.AddMinutes(60).ToOffset(TimeSpan.FromHours(2)));
        var fDst = dst.Evaluate("codex", new("5 часов", 36, utcBase.AddHours(4)), utcBase.AddMinutes(60));
        Assert(Math.Abs((fDst.RatePerHour ?? 0) - 4) < 0.01, "DST UTC delta");

        // Clamping [0, 100].
        var clampStore = new BurnStore();
        clampStore.Record("codex", "5 часов", 150, reset, t0.AddMinutes(-30));
        clampStore.Record("codex", "5 часов", -20, reset, t0);
        Assert(clampStore.All.First().Points[0].Left == 100 && clampStore.All.First().Points[1].Left == 0, "clamp");

        // Weekly window retention: stays fresh at +2h even though 5h would be stale at +61m.
        // 1 pp/h with 80% left: runway 80h -> Critical for 5-day (120h) reset, Ok for 2-day (48h) reset.
        var weeklyCrit = new BurnStore();
        var reset5d = t0.AddDays(5);
        weeklyCrit.Record("codex", "Неделя", 90, reset5d, t0.AddHours(-12));
        weeklyCrit.Record("codex", "Неделя", 88, reset5d, t0.AddHours(-10));
        weeklyCrit.Record("codex", "Неделя", 86, reset5d, t0.AddHours(-8));
        weeklyCrit.Record("codex", "Неделя", 84, reset5d, t0.AddHours(-6));
        weeklyCrit.Record("codex", "Неделя", 82, reset5d, t0.AddHours(-4));
        weeklyCrit.Record("codex", "Неделя", 80, reset5d, t0.AddHours(-2));
        var fwc = weeklyCrit.Evaluate("codex", new("Неделя", 80, reset5d), t0);
        Assert(fwc.Status == BurnStatus.Critical && Math.Abs((fwc.RatePerHour ?? 0) - 1) < 0.05, "weekly critical");
        Assert(Math.Abs((fwc.RunwayHours ?? 0) - 80) < 0.5 && Math.Abs((fwc.DeficitHours ?? 0) - 40) < 0.5, "weekly deficit");

        var weeklyOk = new BurnStore();
        var reset2d = t0.AddDays(2);
        weeklyOk.Record("codex", "Неделя", 90, reset2d, t0.AddHours(-12));
        weeklyOk.Record("codex", "Неделя", 88, reset2d, t0.AddHours(-10));
        weeklyOk.Record("codex", "Неделя", 86, reset2d, t0.AddHours(-8));
        weeklyOk.Record("codex", "Неделя", 84, reset2d, t0.AddHours(-6));
        weeklyOk.Record("codex", "Неделя", 82, reset2d, t0.AddHours(-4));
        weeklyOk.Record("codex", "Неделя", 80, reset2d, t0.AddHours(-2));
        var fwo = weeklyOk.Evaluate("codex", new("Неделя", 80, reset2d), t0);
        Assert(fwo.Status == BurnStatus.Ok && Math.Abs((fwo.RatePerHour ?? 0) - 1) < 0.05, "weekly ok");
        Assert(Math.Abs((fwo.ProjectedPct ?? 0) - 32) < 0.5, "weekly projected");

        // Outlier / spike resistance (Theil-Sen median) & volatility detection.
        var spike = new BurnStore();
        spike.Record("codex", "5 часов", 60, reset, t0.AddMinutes(-90));
        spike.Record("codex", "5 часов", 58, reset, t0.AddMinutes(-60));
        spike.Record("codex", "5 часов", 56, reset, t0.AddMinutes(-30));
        spike.Record("codex", "5 часов", 54, reset, t0.AddMinutes(-15));
        spike.Record("codex", "5 часов", 35, reset, t0.AddMinutes(-10)); // sudden spike
        spike.Record("codex", "5 часов", 34, reset, t0);
        var fs = spike.Evaluate("codex", new("5 часов", 34, reset), t0);
        Assert(fs.Volatile && fs.Line2.Contains("неустойчивый темп", StringComparison.Ordinal), "volatility flag");

        // Ring buffer bound: inserting 200 short-window points caps at <= 120.
        var ring = new BurnStore();
        for (int i = 0; i < 200; i++)
            ring.Record("codex", "5 часов", Math.Max(0, 100 - i * 0.1), reset, t0.AddMinutes(i));
        Assert(ring.All.First().Points.Count <= 120, "ring buffer bounded");

        // Restart persistence, clear, and legacy settings migration.
        string tmp = Path.Combine(Path.GetTempPath(), $"limitstray-burn-{Guid.NewGuid():N}.json");
        try
        {
            var persisted = new BurnStore(tmp);
            persisted.Record("codex", "5 часов", 28, reset, t0.AddMinutes(-60));
            persisted.Record("codex", "5 часов", 24, reset, t0.AddMinutes(-30));
            persisted.Record("codex", "5 часов", 20, reset, t0);
            persisted.Save();
            Assert(!File.ReadAllText(tmp).Contains("@example.com"), "no secrets persisted");
            var reloaded = BurnStore.Load(tmp);
            Assert(reloaded.Evaluate("codex", new("5 часов", 20, reset), t0).Status == BurnStatus.Critical, "reloaded");
            reloaded.Clear();
            Assert(!File.Exists(tmp) && reloaded.All.Count == 0, "cleared");
        }
        finally { if (File.Exists(tmp)) File.Delete(tmp); }

        var migrated = System.Text.Json.JsonSerializer.Deserialize<Settings>("""{"HideEmpty":true,"ResetNews":false,"Hidden":[]}""")!;
        Assert(migrated.ShowForecast, "legacy settings default ShowForecast=true");
        migrated.ShowForecast = false;
        var offSaved = System.Text.Json.JsonSerializer.Deserialize<Settings>(System.Text.Json.JsonSerializer.Serialize(migrated))!;
        Assert(!offSaved.ShowForecast, "ShowForecast=false persists");
    }

    static void CheckResetNews()
    {
        if (new Settings().ResetNews) throw new Exception("External updates must be opt-in");
        var news = ResetNews.Parse("""
        {"updated_at":"2026-03-01T10:00:00Z","last_reset_at":"2026-02-28T10:00:00Z",
         "probabilities":{"rounded_24h":11,"rounded_48h":20},
         "latest_alert":{"kind":"watch","state":"active","window":{
           "start_at":"2026-03-01T11:00:00Z","end_at":"2026-03-01T12:00:00Z"}}}
        """);
        var now = news.Updated;
        var before = news with { Updated = now.AddMinutes(-15), Watch = false };
        var confirmed = news with { Updated = now.AddMinutes(15), Watch = false, Last = now.AddMinutes(10) };
        if (news.Day != 11 || news.TwoDays != 20 || news.Notification(null, now) != null ||
            news.Notification(before, now) == null || news.Notification(news, now) != null ||
            news.Notification(before, now.AddHours(3)) != null || news.Active(now.AddHours(2)) ||
            confirmed.Notification(news, confirmed.Updated) == null ||
            confirmed.Notification(confirmed, confirmed.Updated) != null)
            throw new Exception("Reset alerts");
    }

    static async Task CheckConnection()
    {
        using var listener = new System.Net.Sockets.TcpListener(System.Net.IPAddress.Loopback, 0);
        listener.Start();
        int port = ((System.Net.IPEndPoint)listener.LocalEndpoint).Port;
        using var self = System.Diagnostics.Process.GetCurrentProcess();
        using var other = System.Diagnostics.Process.GetProcessById(4);
        foreach (var owner in new[] { self, other })
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            using var client = LocalServer.Create(owner, port);
            client.DefaultRequestHeaders.Add("X-Test", "dummy");
            var request = client.GetAsync($"http://127.0.0.1:{port}/");
            using var peer = await listener.AcceptTcpClientAsync(timeout.Token).ConfigureAwait(false);
            var stream = peer.GetStream();
            int bytes = await stream.ReadAsync(new byte[1024], timeout.Token).ConfigureAwait(false);
            if (owner == self)
            {
                if (bytes == 0) throw new Exception("Local connection rejected");
                await stream.WriteAsync("HTTP/1.1 204 No Content\r\n\r\n"u8.ToArray(), timeout.Token).ConfigureAwait(false);
                using var response = await request.ConfigureAwait(false);
                response.EnsureSuccessStatusCode();
            }
            else
            {
                if (bytes != 0) throw new Exception("Headers sent to unexpected process");
                try { await request.ConfigureAwait(false); }
                catch (System.Net.Http.HttpRequestException) { continue; }
                throw new Exception("Unexpected server accepted");
            }
        }
    }
}
