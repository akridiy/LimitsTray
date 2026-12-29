using System.Text.Json.Nodes;

static class Check
{
    public static void Run()
    {
        CheckConnection().GetAwaiter().GetResult();
        CheckResetNews();
        CheckBurnRate();
        CheckCodexLive().GetAwaiter().GetResult();
        CheckLocalization();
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

    static void AssertLoc(bool condition, string message)
    {
        if (!condition) throw new Exception("Localization: " + message);
    }

    static void CheckLocalization()
    {
        var ru = System.Globalization.CultureInfo.GetCultureInfo("ru-RU");
        var en = System.Globalization.CultureInfo.GetCultureInfo("en-US");
        var de = System.Globalization.CultureInfo.GetCultureInfo("de-DE");
        var tzPlus5 = TimeZoneInfo.CreateCustomTimeZone("UTC+05", TimeSpan.FromHours(5), "UTC+05", "UTC+05");
        var nowUtc = new DateTimeOffset(2026, 12, 29, 5, 35, 0, TimeSpan.Zero); // 10:35 +05:00

        // 1. Default selection and legacy preservation.
        string tmpDir = Path.Combine(Path.GetTempPath(), $"limitstray-loc-{Guid.NewGuid():N}");
        Directory.CreateDirectory(tmpDir);
        string cfg = Path.Combine(tmpDir, "settings.json");
        try
        {
            AssertLoc(Settings.Load(cfg, ru).Language == "ru", "new config on ru-RU defaults to ru");
            AssertLoc(Settings.Load(cfg, en).Language == "en", "new config on en-US defaults to en");
            AssertLoc(Settings.Load(cfg, de).Language == "en", "new config on non-ru defaults to en");

            File.WriteAllText(cfg, """{"HideEmpty":true,"ResetNews":false,"Hidden":[]}""");
            AssertLoc(Settings.Load(cfg, en).Language == "ru", "legacy config without Language preserves ru");

            File.WriteAllText(cfg, """{"Language":"fr","Hidden":[]}""");
            AssertLoc(Settings.Load(cfg, en).Language == "ru", "invalid Language falls back to ru");

            File.WriteAllText(cfg, """{"Language":"EN","Hidden":[]}""");
            AssertLoc(Settings.Load(cfg, ru).Language == "en", "uppercase EN normalized to en");

            // 2. Persistence across restart, including EN on Russian OS.
            var enCfg = new Settings { Language = "en", ResetNews = true };
            enCfg.Save(cfg);
            var reloadedEn = Settings.Load(cfg, ru);
            AssertLoc(reloadedEn.Language == "en" && reloadedEn.ResetNews, "EN persists on ru-RU OS");

            var ruCfg = new Settings { Language = "ru" };
            ruCfg.Save(cfg);
            AssertLoc(Settings.Load(cfg, en).Language == "ru", "RU persists on en-US OS");
        }
        finally
        {
            if (Directory.Exists(tmpDir)) Directory.Delete(tmpDir, true);
        }

        // 3. Reset date/time formatting and timezone stability.
        var futureLimit = new Limit("5 часов", 20, nowUtc.AddMinutes(90)); // 12:05 +05:00
        AssertLoc(futureLimit.FormatResetDate("ru", tzPlus5) == "29.12 12:05", "RU reset date");
        AssertLoc(futureLimit.FormatResetDate("en", tzPlus5) == "Dec 29, 12:05", "EN reset date");
        AssertLoc(futureLimit.Countdown(nowUtc, "ru") == "1 ч 30 мин", "RU countdown");
        AssertLoc(futureLimit.Countdown(nowUtc, "en") == "1h 30m", "EN countdown");
        AssertLoc(futureLimit.When(nowUtc, "en", tzPlus5) == "Dec 29, 12:05   ·   1h 30m", "EN when");
        AssertLoc(futureLimit.Countdown(nowUtc.AddHours(2), "ru") == "Ждём", "RU expired countdown");
        AssertLoc(futureLimit.Countdown(nowUtc.AddHours(2), "en") == "Pending", "EN expired countdown");
        AssertLoc(futureLimit.When(nowUtc.AddHours(2), "en") == "Waiting for refresh", "EN expired when");
        AssertLoc(new Limit("N", null, null).Countdown(nowUtc, "en") == "No data", "EN null data countdown");
        AssertLoc(new Limit("N", 50, null).Countdown(nowUtc, "en") == "No expiry", "EN no reset countdown");

        // 4. Decimal separator in rate formatting.
        AssertLoc(BurnStore.FormatRate(2.5, "ru") == "2,5", "RU decimal separator comma");
        AssertLoc(BurnStore.FormatRate(2.5, "en") == "2.5", "EN decimal separator dot");
        AssertLoc(BurnStore.FormatRate(8.0, "ru") == "8" && BurnStore.FormatRate(8.0, "en") == "8", "integer rate");

        // 5. 0%, 100%, <1%, missing percent formatting.
        AssertLoc(new Limit("A", 0, null).Percent == "0%", "0% formatting");
        AssertLoc(new Limit("A", 100, null).Percent == "100%", "100% formatting");
        AssertLoc(new Limit("A", 0.4, null).Percent == "<1%", "<1% formatting");
        AssertLoc(new Limit("A", null, null).Percent == "—", "null formatting");

        // 6. Forecast EN/RU strings & no "insufficient data" jargon.
        var emptyStore = new BurnStore();
        var unkEn = emptyStore.Evaluate("codex", new("5 часов", 20, nowUtc.AddHours(3)), nowUtc, "en");
        AssertLoc(unkEn.Status == BurnStatus.Unknown, "unknown status");
        AssertLoc(unkEn.Line1 == "Forecast unavailable" && unkEn.Line2 == "Forecast unavailable", "EN unavailable forecast lines");
        AssertLoc(!unkEn.Line1.Contains("insufficient", StringComparison.OrdinalIgnoreCase) &&
                  !unkEn.Line2.Contains("insufficient", StringComparison.OrdinalIgnoreCase), "no insufficient data wording");
        AssertLoc(unkEn.SimpleText(nowUtc, tzPlus5, "en") == "Forecast unavailable", "EN simple unavailable");
        AssertLoc(unkEn.SimpleText(nowUtc, tzPlus5, "ru") == "Прогноз недоступен", "RU simple unavailable");

        var crit = new BurnForecast(BurnStatus.Critical, 6, 3 + 20.0 / 60.0, -5, 0.5, false, 6, 6, "", "");
        AssertLoc(crit.SimpleText(nowUtc, tzPlus5, "en") == "About 3h 20m left at this pace (until 13:55)",
            $"EN short runway: {crit.SimpleText(nowUtc, tzPlus5, "en")}");
        AssertLoc(crit.SimpleText(nowUtc, tzPlus5, "ru") == "Хватит примерно на 3 ч 20 мин (до 13:55)",
            $"RU short runway: {crit.SimpleText(nowUtc, tzPlus5, "ru")}");
        var longCrit = new BurnForecast(BurnStatus.Critical, 1, 51, -10, 5, false, 1, 1, "", "");
        AssertLoc(longCrit.SimpleText(nowUtc, tzPlus5, "en") == "About 2d 3h left at this pace (until Dec 31, 13:35)",
            $"EN long runway: {longCrit.SimpleText(nowUtc, tzPlus5, "en")}");
        var ok = new BurnForecast(BurnStatus.Ok, 2, 10, 12, 0, false, 2, 2, "", "");
        AssertLoc(ok.SimpleText(nowUtc, tzPlus5, "en") == "Lasts until reset", "EN ok simple text");
        AssertLoc(ok.SimpleText(nowUtc, tzPlus5, "ru") == "Хватит до сброса", "RU ok simple text");

        // 7. Window label localization keeps product/model names intact and CLI parse keys stable.
        AssertLoc(L.WindowName("5 часов", "en") == "5 hours", "window 5h");
        AssertLoc(L.WindowName("Неделя", "en") == "Weekly", "window weekly");
        AssertLoc(L.WindowName("Сутки", "en") == "Daily", "window daily");
        AssertLoc(L.WindowName("Основной", "en") == "Primary", "window primary");
        AssertLoc(L.WindowName("Дополнительный", "en") == "Secondary", "window secondary");
        AssertLoc(L.WindowName("Gemini · 5 часов", "en") == "Gemini · 5 hours", "group window");
        AssertLoc(L.WindowName("Claude", "en") == "Claude", "model name unchanged");
        AssertLoc(L.WindowName("12 ч", "en") == "12 h", "hours unit");
        AssertLoc(L.WindowName("45 мин", "en") == "45 min", "minutes unit");
        AssertLoc(L.WindowName("5 часов", "ru") == "5 часов", "RU window unchanged");

        var parsedLive = CodexLive.ParseRateLimitsResult(JsonNode.Parse("""
        {"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":80,"windowDurationMins":300,"resetsAt":1798533300}}}}
        """), nowUtc);
        AssertLoc(parsedLive != null && parsedLive.Rows[0].Name == "5 часов" && parsedLive.Rows[0].Percent == "20%",
            "CLI parse key stability");

        // 8. ResetNews localized schedule & notifications.
        var idleNews = new ResetNews(nowUtc, nowUtc.AddHours(-2), 10, 20, false, null, null, null);
        AssertLoc(idleNews.Schedule(nowUtc, "en") == "No active alerts", "EN no active alerts");
        AssertLoc(idleNews.Schedule(nowUtc, "ru") == "Нет активных анонсов", "RU no active alerts");
        var watchNews = new ResetNews(nowUtc.AddMinutes(10), idleNews.Last, 15, 25, true,
            nowUtc.AddHours(1), nowUtc.AddHours(2), null);
        var watchNoteEn = watchNews.Notification(idleNews, nowUtc.AddMinutes(10), "en", tzPlus5);
        var watchNoteRu = watchNews.Notification(idleNews, nowUtc.AddMinutes(10), "ru", tzPlus5);
        AssertLoc(watchNoteEn == "Possible Codex reset. Dec 29, 11:35 – Dec 29, 12:35", $"EN watch note: {watchNoteEn}");
        AssertLoc(watchNoteRu == "Возможен сброс Codex. 29.12 11:35 – 29.12 12:35", $"RU watch note: {watchNoteRu}");
        var doneNews = watchNews with { Updated = nowUtc.AddMinutes(20), Watch = false, Last = nowUtc.AddMinutes(15) };
        AssertLoc(doneNews.Notification(watchNews, nowUtc.AddMinutes(20), "en", tzPlus5) ==
            "Codex reset detected at 10:50. Check your limits.", "EN reset note");
        AssertLoc(doneNews.Notification(watchNews, nowUtc.AddMinutes(20), "ru", tzPlus5) ==
            "Зафиксирован сброс Codex в 10:50. Проверьте свои лимиты.", "RU reset note");
    }

    static void Assert(bool condition, string message)
    {
        if (!condition) throw new Exception("BurnRate: " + message);
    }

    static void AssertCodex(bool condition, string message)
    {
        if (!condition) throw new Exception("CodexLive: " + message);
    }

    static async Task CheckCodexLive()
    {
        var t0 = new DateTimeOffset(2026, 3, 1, 10, 0, 0, TimeSpan.Zero);
        long reset5h = t0.AddHours(3).ToUnixTimeSeconds();
        long reset7d = t0.AddDays(5).ToUnixTimeSeconds();

        // 1. Official RPC request shapes: read-only, no credentials or model turns.
        var initJson = JsonNode.Parse(CodexLive.BuildInitializeRequest(1))!.AsObject();
        var notifJson = JsonNode.Parse(CodexLive.BuildInitializedNotification())!.AsObject();
        var readJson = JsonNode.Parse(CodexLive.BuildRateLimitsReadRequest(2))!.AsObject();
        AssertCodex(initJson["method"]?.ToString() == "initialize" && (int?)initJson["id"] == 1, "initialize request");
        AssertCodex(initJson["params"]?["clientInfo"]?["version"]?.ToString() == CodexLive.ClientVersion, "clientInfo version");
        AssertCodex(notifJson["method"]?.ToString() == "initialized" && notifJson["id"] == null, "initialized notification");
        AssertCodex(readJson["method"]?.ToString() == "account/rateLimits/read" && (int?)readJson["id"] == 2, "rateLimits read request");

        // 2. 100 => 0, 0 => 100, and 300/10080 window naming.
        var fullUsed = CodexLive.ParseRateLimitsResult(JsonNode.Parse("""
        {"rateLimitsByLimitId":{"codex":{"accountId":"acct-1","primary":{"usedPercent":100,"windowDurationMins":300,"resetsAt":R5},"secondary":{"usedPercent":0,"windowDurationMins":10080,"resetsAt":R7}}}}
        """.Replace("R5", reset5h.ToString()).Replace("R7", reset7d.ToString())), t0);
        AssertCodex(fullUsed != null && fullUsed.Source == SourceKind.Live, "fullUsed parsed as Live");
        AssertCodex(fullUsed!.Rows.Length == 2, "fullUsed row count");
        AssertCodex(fullUsed.Rows[0].Name == "5 часов" && fullUsed.Rows[0].Left == 0 && fullUsed.Rows[0].Percent == "0%", "100 => 0");
        AssertCodex(fullUsed.Rows[1].Name == "Неделя" && fullUsed.Rows[1].Left == 100 && fullUsed.Rows[1].Percent == "100%", "0 => 100");
        AssertCodex(fullUsed.Account != null && !fullUsed.Account.Contains("acct-1"), "accountId hashed");

        // 3. missing != 0 (usedPercent omitted with metadata stays null / "—"; completely empty skipped).
        var missing = CodexLive.ParseRateLimitsResult(JsonNode.Parse("""
        {"rateLimitsByLimitId":{"codex":{"primary":{"windowDurationMins":300,"resetsAt":R5},"secondary":{}}}}
        """.Replace("R5", reset5h.ToString())), t0);
        AssertCodex(missing != null && missing.Rows.Length == 1, "missing keeps metadata row and skips empty");
        AssertCodex(missing!.Rows[0].Left == null && missing.Rows[0].Percent == "—", "missing != 0");

        // 4. Strict bucket selection: wrong bucket must not fall back to rateLimits.
        var wrongMap = CodexLive.ParseRateLimitsResult(JsonNode.Parse("""
        {"rateLimitsByLimitId":{"other":{"primary":{"usedPercent":10,"windowDurationMins":300,"resetsAt":R5}}},"rateLimits":{"primary":{"usedPercent":5,"windowDurationMins":300,"resetsAt":R5}}}
        """.Replace("R5", reset5h.ToString())), t0);
        AssertCodex(wrongMap == null, "wrong bucket in map must return null without fallback");

        var wrongLegacy = CodexLive.ParseRateLimitsResult(JsonNode.Parse("""
        {"rateLimits":{"limitId":"other","primary":{"usedPercent":10,"windowDurationMins":300,"resetsAt":R5}}}
        """.Replace("R5", reset5h.ToString())), t0);
        AssertCodex(wrongLegacy == null, "wrong legacy limitId must return null");

        var okLegacy = CodexLive.ParseRateLimitsResult(JsonNode.Parse("""
        {"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":R5}}}
        """.Replace("R5", reset5h.ToString())), t0);
        AssertCodex(okLegacy != null && okLegacy.Rows[0].Left == 75, "legacy without limitId accepted");

        // 5. Response matching ignores noise, malformed JSON, notifications, and wrong IDs.
        var streamText = string.Join("\n", [
            "",
            "{not-json",
            """{"method":"notification","params":{}}""",
            """{"id":99,"result":{"rateLimitsByLimitId":{"codex":{}}}}""",
            """{"id":2,"result":{"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":20,"windowDurationMins":300}}}}}"""
        ]) + "\n";
        using var stream = new MemoryStream(System.Text.Encoding.UTF8.GetBytes(streamText));
        using var reader = new StreamReader(stream);
        var matched = await CodexLive.ReadMatchingResponseAsync(reader, 2, CancellationToken.None).ConfigureAwait(false);
        AssertCodex(matched != null && (int?)matched["id"] == 2, "matched expected RPC id");

        // 6. Error classification and cmd-shim safety.
        AssertCodex(CodexLive.ClassifyError(JsonNode.Parse("""{"code":401,"message":"nope"}""")!) == CodexFetchStatus.AuthOrPolicyError, "401 auth error");
        AssertCodex(CodexLive.ClassifyError(JsonNode.Parse("""{"code":-32000,"message":"Please login again"}""")!) == CodexFetchStatus.AuthOrPolicyError, "login message auth error");
        AssertCodex(CodexLive.ClassifyError(JsonNode.Parse("""{"code":-32000,"message":"temporary timeout"}""")!) == CodexFetchStatus.TransientError, "transient error");
        AssertCodex(!CodexLive.IsSafePath(@"C:\tools\codex&calc.cmd"), "reject unsafe &");
        AssertCodex(!CodexLive.IsSafePath("C:\\tools\\codex\"x.cmd"), "reject unsafe quote");
        AssertCodex(CodexLive.IsSafePath(@"C:\Program Files\nodejs\codex.exe"), "allow normal path");

        // 7. Stale/failed fallback and burn-rate exclusion of non-live snapshots.
        AssertCodex(!fullUsed.IsStale(t0), "fresh live snapshot not stale");
        AssertCodex(fullUsed.IsStale(t0.AddMinutes(31)), "old live snapshot is stale");
        AssertCodex(fullUsed.IsStale(t0.AddHours(3)), "expired reset snapshot is stale");
        var logsSnap = fullUsed with { Source = SourceKind.FallbackLogs };
        var cacheSnap = fullUsed with { Source = SourceKind.Cache };
        AssertCodex(logsSnap.IsStale(t0) && cacheSnap.IsStale(t0), "logs/cache always stale");
        var burn = new BurnStore();
        AssertCodex(!burn.RecordSnapshot("codex", logsSnap), "logs snapshot excluded from burn history");
        AssertCodex(!burn.RecordSnapshot("codex", cacheSnap), "cache snapshot excluded from burn history");
        AssertCodex(burn.RecordSnapshot("codex", fullUsed), "live snapshot recorded in burn history");

        // 8. Reset and account separation via official RPC snapshots.
        var acctB = CodexLive.ParseRateLimitsResult(JsonNode.Parse("""
        {"rateLimitsByLimitId":{"codex":{"accountId":"acct-2","primary":{"usedPercent":5,"windowDurationMins":300,"resetsAt":R5}}}}
        """.Replace("R5", reset5h.ToString())), t0.AddMinutes(5))!;
        AssertCodex(acctB.Account != fullUsed.Account, "different accounts have different hashes");
        var sepStore = new BurnStore();
        sepStore.RecordSnapshot("codex", fullUsed with { Rows = [new("5 часов", 80, t0.AddHours(3))] });
        long ep1 = sepStore.All.First().Epoch;
        sepStore.RecordSnapshot("codex", acctB);
        long ep2 = sepStore.All.First().Epoch;
        AssertCodex(ep2 == ep1 + 1, "account switch starts new epoch");
        var shiftedReset = CodexLive.ParseRateLimitsResult(JsonNode.Parse("""
        {"rateLimitsByLimitId":{"codex":{"accountId":"acct-2","primary":{"usedPercent":10,"windowDurationMins":300,"resetsAt":R_SHIFT}}}}
        """.Replace("R_SHIFT", t0.AddHours(7).ToUnixTimeSeconds().ToString())), t0.AddMinutes(10))!;
        sepStore.RecordSnapshot("codex", shiftedReset);
        AssertCodex(sepStore.All.First().Epoch == ep2 + 1, "reset shift starts new epoch");

        // 9. Refresh coalescing / throttling / backoff and ReaderOverride fallback.
        var coord = new RefreshCoordinator();
        AssertCodex(coord.ShouldAttemptLive(t0, fromHover: true), "initial hover allowed");
        coord.MarkLiveAttempt(t0);
        AssertCodex(!coord.ShouldAttemptLive(t0.AddSeconds(5), fromHover: true), "hover throttled within 10s");
        AssertCodex(coord.ShouldAttemptLive(t0.AddSeconds(10), fromHover: true), "hover allowed at 10s");
        AssertCodex(!coord.ShouldAttemptLive(t0.AddSeconds(20), fromHover: false), "background throttled within 25s");
        AssertCodex(coord.ShouldAttemptLive(t0.AddSeconds(25), fromHover: false), "background allowed at 25s");

        coord.RecordLiveResult(CodexFetchStatus.TransientError, t0);
        AssertCodex(coord.ConsecutiveFailures == 1, "failure counted");
        AssertCodex(!coord.ShouldAttemptLive(t0.AddSeconds(14), fromHover: true), "transient backoff blocks");
        AssertCodex(coord.ShouldAttemptLive(t0.AddSeconds(15), fromHover: true), "transient backoff elapsed");
        coord.RecordLiveResult(CodexFetchStatus.Ok, t0.AddSeconds(16));
        AssertCodex(coord.ConsecutiveFailures == 0 && !coord.AuthOrPolicyBlocked, "ok clears backoff");

        coord.RecordLiveResult(CodexFetchStatus.Unavailable, t0.AddSeconds(20));
        AssertCodex(!coord.ShouldAttemptLive(t0.AddSeconds(139), fromHover: true), "unavailable backoff blocks");
        AssertCodex(coord.ShouldAttemptLive(t0.AddSeconds(140), fromHover: true), "unavailable backoff elapsed");

        coord.RecordLiveResult(CodexFetchStatus.AuthOrPolicyError, t0.AddSeconds(141));
        AssertCodex(coord.AuthOrPolicyBlocked && !coord.ShouldAttemptLive(t0.AddHours(10), fromHover: true), "auth blocks live retries");

        var prevOverride = CodexLive.ReaderOverride;
        try
        {
            CodexLive.ReaderOverride = _ => Task.FromResult(new CodexReadResult(CodexFetchStatus.TransientError, null));
            var res = await CodexLive.ReadAsync().ConfigureAwait(false);
            AssertCodex(res.Status == CodexFetchStatus.TransientError && res.Snapshot == null, "override transient failure");
        }
        finally
        {
            CodexLive.ReaderOverride = prevOverride;
        }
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

        // Simple single-line Russian forecast presentation (deterministic local timezone).
        var tzPlus5 = TimeZoneInfo.CreateCustomTimeZone("UTC+05", TimeSpan.FromHours(5), "UTC+05", "UTC+05");
        var localNow = new DateTimeOffset(2026, 12, 28, 5, 35, 0, TimeSpan.Zero); // 10:35 +05:00
        var shortRunway = new BurnForecast(BurnStatus.Critical, 6, 3 + 20.0 / 60.0, -5, 0.5, false, 6, 6, "", "");
        Assert(shortRunway.SimpleText(localNow, tzPlus5) == "Хватит примерно на 3 ч 20 мин (до 13:55)",
            $"simple short exhaustion: {shortRunway.SimpleText(localNow, tzPlus5)}");
        var longRunway = new BurnForecast(BurnStatus.Critical, 1, 51, -10, 5, false, 1, 1, "", "");
        Assert(longRunway.SimpleText(localNow, tzPlus5) == "Хватит примерно на 2 д 3 ч (до 30.12 13:35)",
            $"simple long exhaustion: {longRunway.SimpleText(localNow, tzPlus5)}");
        Assert(f2.SimpleText(localNow, tzPlus5) == "Хватит до сброса", "simple lasts until reset (ok)");
        Assert(fw.SimpleText(localNow, tzPlus5) == "Хватит до сброса", "simple lasts until reset (warning)");
        Assert(fz.SimpleText(localNow, tzPlus5) == "Хватит до сброса", "simple lasts until reset (zero burn)");
        Assert(f3.SimpleText(localNow, tzPlus5) == "Прогноз недоступен", "simple unknown");
        Assert(fast.Evaluate("codex", new("5 часов", 20, t0.AddMinutes(-1)), t0).SimpleText(localNow, tzPlus5) == "Прогноз недоступен", "simple expired");
        Assert(fast.Evaluate("codex", new("5 часов", null, reset), t0).SimpleText(localNow, tzPlus5) == "Прогноз недоступен", "simple missing");
        Assert(fast.Evaluate("codex", new("5 часов", 0, reset), t0).SimpleText(localNow, tzPlus5) == "Прогноз недоступен", "simple already zero");
        var volatileCrit = new BurnForecast(BurnStatus.Critical, 6, 3.0, -5, 0.5, true, 2, 10, "", "");
        Assert(volatileCrit.SimpleText(localNow, tzPlus5) == "Прогноз недоступен", "simple volatile");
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
