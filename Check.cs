using System.Text.Json.Nodes;

static class Check
{
    public static void Run()
    {
        CheckConnection().GetAwaiter().GetResult();
        CheckResetNews();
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
