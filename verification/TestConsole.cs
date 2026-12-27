// Verification only. The release has no dependency on this ConPTY host.
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace ShellWave.Verification
{
    public sealed class TestConsole : IDisposable
    {
        [StructLayout(LayoutKind.Sequential)]
        struct Startup
        {
            public int size;
            public IntPtr reserved, desktop, title;
            public int x, y, width, height, columns, rows, fill, flags;
            public short show, reservedSize;
            public IntPtr extra, input, output, error, attributes;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct Child { public IntPtr process, thread; public int pid, tid; }

        const string Kernel = "kernel32.dll";
        [DllImport(Kernel, SetLastError=true)]
        static extern bool CreatePipe(out SafeFileHandle read, out SafeFileHandle write, IntPtr security, int size);
        [DllImport(Kernel)]
        static extern int CreatePseudoConsole(int size, SafeFileHandle input, SafeFileHandle output, int flags, out IntPtr console);
        [DllImport(Kernel)]
        static extern int ResizePseudoConsole(IntPtr console, int size);
        [DllImport(Kernel)]
        static extern void ClosePseudoConsole(IntPtr console);
        [DllImport(Kernel, SetLastError=true)]
        static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr bytes);
        [DllImport(Kernel, SetLastError=true)]
        static extern bool UpdateProcThreadAttribute(IntPtr list, int flags, IntPtr key, IntPtr value, IntPtr size, IntPtr prev, IntPtr written);
        [DllImport(Kernel)]
        static extern void DeleteProcThreadAttributeList(IntPtr list);
        [DllImport(Kernel, SetLastError=true, CharSet=CharSet.Unicode)]
        static extern bool CreateProcess(string path, StringBuilder command, IntPtr ps, IntPtr ts, bool inherit,
            uint flags, IntPtr env, string cwd, ref Startup info, out Child child);
        [DllImport(Kernel)]
        static extern uint WaitForSingleObject(IntPtr handle, uint ms);
        [DllImport(Kernel, SetLastError=true)]
        static extern bool GetExitCodeProcess(IntPtr process, out int code);
        [DllImport(Kernel)]
        static extern bool CloseHandle(IntPtr handle);

        IntPtr console, process;
        FileStream input, output;
        Thread reader;
        readonly StringBuilder transcript = new StringBuilder();
        readonly Stopwatch elapsed = new Stopwatch();
        public long FirstTitleMs { get; private set; }

        static void Check(bool ok)
        {
            if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error());
        }

        public TestConsole(string root, bool version) : this(root, version, false) {}

        public TestConsole(string root, bool version, bool deviceLogin) : this(root, version, deviceLogin, false) {}

        public TestConsole(string root, bool version, bool deviceLogin, bool watch) : this(root, version, deviceLogin, watch, false) {}

        public TestConsole(string root, bool version, bool deviceLogin, bool watch, bool all)
        {
            SafeFileHandle readIn = null, writeIn = null, readOut = null, writeOut = null;
            try
            {
                Check(CreatePipe(out readIn, out writeIn, IntPtr.Zero, 0));
                Check(CreatePipe(out readOut, out writeOut, IntPtr.Zero, 0));
                input = new FileStream(writeIn, FileAccess.Write);
                output = new FileStream(readOut, FileAccess.Read);
                Marshal.ThrowExceptionForHR(CreatePseudoConsole(80 | (24 << 16), readIn, writeOut, 0, out console));
                reader = new Thread(Drain) { IsBackground = true };
                reader.Start();
                Launch(root, version, deviceLogin, watch, all);
            }
            catch
            {
                Dispose();
                if (writeIn != null) writeIn.Dispose();
                if (readOut != null) readOut.Dispose();
                throw;
            }
            finally
            {
                if (readIn != null) readIn.Dispose();
                if (writeOut != null) writeOut.Dispose();
            }
        }

        void Launch(string root, bool version, bool deviceLogin, bool watch, bool all)
        {
            // STARTF_USESTDHANDLES with null handles lets the pseudoconsole supply
            // the child's streams even when the parent runs with redirected I/O.
            var info = new Startup { size = Marshal.SizeOf(typeof(Startup)), flags = 0x100 };
            IntPtr size = IntPtr.Zero;
            InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref size);
            info.attributes = Marshal.AllocHGlobal(size);
            bool initialized = false;
            try
            {
                Check(InitializeProcThreadAttributeList(info.attributes, 1, 0, ref size));
                initialized = true;
                Check(UpdateProcThreadAttribute(info.attributes, 0, new IntPtr(0x20016), console,
                    new IntPtr(IntPtr.Size), IntPtr.Zero, IntPtr.Zero));
                Child child;
                string command = all ? " tasks watch all" : watch ? " tasks watch abcdef123456" : deviceLogin ? " auth login codex --device-auth" : (version ? " version" : "");
                var args = new StringBuilder("cmd.exe /d /c shellwave" + command);
                elapsed.Start();
                Check(CreateProcess(Path.Combine(Environment.SystemDirectory, "cmd.exe"), args, IntPtr.Zero,
                    IntPtr.Zero, false, 0x80000, IntPtr.Zero, root, ref info, out child));
                process = child.process;
                CloseHandle(child.thread);
            }
            finally
            {
                if (initialized) DeleteProcThreadAttributeList(info.attributes);
                Marshal.FreeHGlobal(info.attributes);
            }
        }

        // Drain concurrently, including during shutdown. Never time the terminal's own startup escapes.
        void Drain()
        {
            try
            {
                var stream = new StreamReader(output, Encoding.UTF8);
                var data = new char[4096];
                int count;
                while ((count = stream.Read(data, 0, data.Length)) > 0)
                {
                    lock (transcript)
                    {
                        transcript.Append(data, 0, count);
                        if (FirstTitleMs == 0 && transcript.ToString().Contains("ShellWave CLI "))
                            FirstTitleMs = elapsed.ElapsedMilliseconds;
                    }
                }
            }
            catch (IOException) { }
            catch (ObjectDisposedException) { }
        }

        public string Read()
        {
            lock (transcript) { return transcript.ToString(); }
        }
        public void Send(string text)
        {
            byte[] data = Encoding.UTF8.GetBytes(text);
            input.Write(data, 0, data.Length);
            input.Flush();
        }
        public void Resize(int width, int height)
        {
            Marshal.ThrowExceptionForHR(ResizePseudoConsole(console, width | (height << 16)));
        }
        public int Finish()
        {
            if (WaitForSingleObject(process, 15000) != 0) throw new TimeoutException("Console command did not exit.");
            int code;
            Check(GetExitCodeProcess(process, out code));
            Dispose();
            return code;
        }
        public void Dispose()
        {
            if (input != null) input.Dispose();
            if (console != IntPtr.Zero) { ClosePseudoConsole(console); console = IntPtr.Zero; }
            if (process != IntPtr.Zero) { CloseHandle(process); process = IntPtr.Zero; }
            if (reader != null && reader.IsAlive) reader.Join(3000);
            if (output != null) output.Dispose();
        }
    }
}
