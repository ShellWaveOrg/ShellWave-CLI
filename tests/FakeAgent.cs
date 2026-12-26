// A simulated agent for tests. It never opens a network connection.
// The file name (claude, codex, grok, opencode) selects the output format.
// SWFAKE_MODE: ok, fail, auth, limit, slow, flood, tree, noise, edit, silent
// SWFAKE_TEXT: answer text. SWFAKE_LOG: folder that receives what the agent saw.
using System;
using System.Collections;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;

public static class FakeAgent {
    private static string Env(string name, string fallback) {
        string value = Environment.GetEnvironmentVariable(name);
        return String.IsNullOrEmpty(value) ? fallback : value;
    }
    private static string Quote(string text) {
        StringBuilder result = new StringBuilder("\"");
        foreach (char c in text) {
            if (c == '"' || c == '\\') result.Append('\\').Append(c);
            else if (c < ' ') result.Append("\\u").Append(((int)c).ToString("x4"));
            else result.Append(c);
        }
        return result.Append('"').ToString();
    }
    public static int Main(string[] args) {
        UTF8Encoding utf8 = new UTF8Encoding(false);
        Stream output = Console.OpenStandardOutput();
        Action<string> print = delegate(string line) {
            byte[] bytes = utf8.GetBytes(line + "\n");
            output.Write(bytes, 0, bytes.Length);
            output.Flush();
        };
        string name = Path.GetFileNameWithoutExtension(Process.GetCurrentProcess().MainModule.FileName).ToLowerInvariant();
        string mode = Env("SWFAKE_MODE_" + name.ToUpperInvariant(), Env("SWFAKE_MODE", "ok"));
        if (args.Length == 1 && args[0] == "--version") { print(Env("SWFAKE_VERSION", "2.6.7")); return 0; }
        if (args.Length == 1 && args[0] == "--sleep") { Thread.Sleep(60000); return 0; }
        MemoryStream input = new MemoryStream();
        Console.OpenStandardInput().CopyTo(input);
        string prompt = utf8.GetString(input.ToArray());
        int at = Array.IndexOf(args, "--prompt-file");
        if (at >= 0) prompt = File.ReadAllText(args[at + 1], utf8);
        string log = Env("SWFAKE_LOG", "");
        if (log != "") {
            File.WriteAllText(Path.Combine(log, name + ".args.txt"), String.Join("\n", args), utf8);
            File.WriteAllText(Path.Combine(log, name + ".prompt.txt"), prompt, utf8);
            File.WriteAllText(Path.Combine(log, name + ".cwd.txt"), Environment.CurrentDirectory, utf8);
            StringBuilder env = new StringBuilder();
            foreach (DictionaryEntry item in Environment.GetEnvironmentVariables()) env.Append(item.Key).Append('=').Append(item.Value).Append('\n');
            File.WriteAllText(Path.Combine(log, name + ".env.txt"), env.ToString(), utf8);
        }
        if (mode.StartsWith("reconnect")) {
            Console.Error.WriteLine("PRIVATE user@example.com: Reconnect OpenCode Console to continue.");
            if (mode == "reconnect-timeout") Thread.Sleep(60000);
            if (mode == "reconnect-error") return 1;
        }
        if (mode == "slow") Thread.Sleep(60000);
        if (mode == "tree") {
            Process child = Process.Start(new ProcessStartInfo(Process.GetCurrentProcess().MainModule.FileName, "--sleep") { UseShellExecute = false });
            if (log != "") File.WriteAllText(Path.Combine(log, name + ".child.txt"), child.Id.ToString(), utf8);
            Thread.Sleep(60000);
        }
        if (mode == "flood") {
            byte[] block = new byte[1 << 20];
            for (int i = 0; i < 64; i++) output.Write(block, 0, block.Length);
            return 0;
        }
        if (mode == "edit") File.AppendAllText("agent-edit.txt", "edited\n", utf8);
        if (mode == "silent") return 0;
        string text = Env("SWFAKE_TEXT", "Answer from " + name);
        string problem = null;
        if (mode == "fail") problem = "PRIVATE_NATIVE_ERROR user@example.com";
        if (mode == "auth") problem = "Not logged in. Please run /login user@example.com";
        if (mode == "limit") problem = "You have hit your usage limit user@example.com";
        if (mode == "noise") Console.Error.WriteLine("warning: PRIVATE_NOISE");
        if (name == "claude") {
            bool bad = problem != null;
            print("{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":" + (bad ? "true" : "false") + ",\"result\":" + Quote(bad ? problem : text) +
                ",\"session_id\":\"claude-session-1\",\"total_cost_usd\":0.0125,\"usage\":{\"input_tokens\":100,\"cache_read_input_tokens\":20,\"cache_creation_input_tokens\":5,\"output_tokens\":30},\"permission_denials\":[]}");
            return bad ? 1 : 0;
        }
        if (name == "grok") {
            if (problem != null) { print("{\"type\":\"error\",\"message\":" + Quote(problem) + "}"); return 1; }
            print("{\n  \"text\": " + Quote(text) + ",\n  \"stopReason\": \"end_turn\",\n  \"sessionId\": \"grok-session-1\",\n  \"usage\": {\"input_tokens\": 40, \"output_tokens\": 12}\n}");
            return 0;
        }
        if (name == "codex") {
            print("{\"type\":\"thread.started\",\"thread_id\":\"codex-session-1\"}");
            if (problem != null) { print("{\"type\":\"turn.failed\",\"error\":{\"message\":" + Quote(problem) + "}}"); return 1; }
            print("{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":\"Thinking first\"}}");
            print("{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":" + Quote(text) + "}}");
            print("{\"type\":\"turn.completed\",\"usage\":{\"input_tokens\":70,\"cached_input_tokens\":10,\"output_tokens\":21}}");
            return 0;
        }
        if (problem != null) { print("{\"type\":\"error\",\"sessionID\":\"ses_1\",\"error\":{\"name\":\"Error\",\"data\":{\"message\":" + Quote(problem) + "}}}"); return 1; }
        print("{\"type\":\"text\",\"sessionID\":\"ses_1\",\"part\":{\"messageID\":\"m1\",\"text\":\"Looking\"}}");
        print("{\"type\":\"step_finish\",\"sessionID\":\"ses_1\",\"part\":{\"cost\":0.01,\"tokens\":{\"input\":10,\"output\":2,\"cache\":{\"read\":1,\"write\":0}}}}");
        int half = text.Length / 2;
        print("{\"type\":\"text\",\"sessionID\":\"ses_1\",\"part\":{\"messageID\":\"m2\",\"text\":" + Quote(text.Substring(0, half)) + "}}");
        print("{\"type\":\"text\",\"sessionID\":\"ses_1\",\"part\":{\"messageID\":\"m2\",\"text\":" + Quote(text.Substring(half)) + "}}");
        print("{\"type\":\"step_finish\",\"sessionID\":\"ses_1\",\"part\":{\"cost\":0.02,\"tokens\":{\"input\":20,\"output\":3,\"cache\":{\"read\":0,\"write\":0}}}}");
        return 0;
    }
}
