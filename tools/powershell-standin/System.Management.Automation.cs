// Stand-in for System.Management.Automation 3.0.0.0 (Windows PowerShell), for
// Wine Mono.  Wine has no PowerShell.  Some Windows installers run small helpers
// built with PS2EXE, which host PowerShell in-process through this assembly; with
// no assembly the helper cannot start and the installer treats that as a failure.
//
// This stand-in provides the types PS2EXE's runner uses.  It does NOT run
// PowerShell: a script given to it is skipped, a note is written to standard
// error, and the invocation completes with no output and no error, so the
// helper exits with code 0.  Only install it where skipping a helper's script is
// known to be harmless.
//
// Nothing in this repository builds or installs it yet. It is delay-signed under
// the real assembly's identity: build it with the public key taken from a copy of
// the real assembly (sn -p System.Management.Automation.dll key.snk), which is
// not included here.
using System;
using System.Collections;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Globalization;
using System.Reflection;
using System.Security;
using System.Threading;

[assembly: AssemblyVersion("3.0.0.0")]
[assembly: AssemblyFileVersion("3.0.0.0")]
[assembly: AssemblyTitle("System.Management.Automation stand-in for Wine (runs no scripts)")]
[assembly: AssemblyDelaySign(true)]

namespace System.Management.Automation
{
    public class PSObject
    {
        object baseObject;
        public PSObject() { }
        public PSObject(object obj) { baseObject = obj; }
        public object BaseObject { get { return baseObject; } }
        public object ImmediateBaseObject { get { return baseObject; } }
        public override string ToString() { return baseObject == null ? "" : baseObject.ToString(); }
    }

    public class ErrorRecord
    {
        Exception exception;
        public ErrorRecord(Exception exception, string errorId, ErrorCategory errorCategory, object targetObject) { this.exception = exception; }
        public Exception Exception { get { return exception; } }
        public override string ToString() { return exception == null ? "" : exception.Message; }
    }

    public enum ErrorCategory { NotSpecified = 0 }

    public class InformationRecord { public object MessageData { get { return null; } } }
    public class WarningRecord { public string Message { get { return ""; } } }
    public class VerboseRecord { public string Message { get { return ""; } } }
    public class DebugRecord { public string Message { get { return ""; } } }
    public class ProgressRecord
    {
        public ProgressRecord(int activityId, string activity, string statusDescription) { ActivityId = activityId; Activity = activity; StatusDescription = statusDescription; }
        public int ActivityId { get; set; }
        public string Activity { get; set; }
        public string StatusDescription { get; set; }
        public string CurrentOperation { get; set; }
        public int ParentActivityId { get; set; }
        public int PercentComplete { get; set; }
        public int SecondsRemaining { get; set; }
        public ProgressRecordType RecordType { get; set; }
    }
    public enum ProgressRecordType { Processing = 0, Completed = 1 }

    public class DataAddedEventArgs : EventArgs
    {
        int index;
        public DataAddedEventArgs(int index) { this.index = index; }
        public int Index { get { return index; } }
        public Guid PowerShellInstanceId { get { return Guid.Empty; } }
    }

    public class DataAddingEventArgs : EventArgs
    {
        public object ItemAdded { get { return null; } }
        public Guid PowerShellInstanceId { get { return Guid.Empty; } }
    }

    public class PSDataCollection<T> : IList<T>, IList, IDisposable
    {
        readonly List<T> items = new List<T>();
        bool complete;
        public event EventHandler<DataAddedEventArgs> DataAdded;
        public event EventHandler<DataAddingEventArgs> DataAdding;
        public event EventHandler Completed;
        public PSDataCollection() { }
        public PSDataCollection(int capacity) { }
        public PSDataCollection(IEnumerable<T> items) { this.items.AddRange(items); }
        public bool IsOpen { get { return !complete; } }
        public bool BlockingEnumerator { get; set; }
        public int DataAddedCount { get; set; }
        public bool EnumeratorNeverBlocks { get; set; }
        public void Complete() { complete = true; EventHandler h = Completed; if (h != null) h(this, EventArgs.Empty); }
        public Collection<T> ReadAll() { Collection<T> r = new Collection<T>(new List<T>(items)); items.Clear(); return r; }
        public T this[int index] { get { return items[index]; } set { items[index] = value; } }
        public int Count { get { return items.Count; } }
        public bool IsReadOnly { get { return false; } }
        public void Add(T item)
        {
            if (DataAdding != null) DataAdding(this, new DataAddingEventArgs());
            items.Add(item);
            EventHandler<DataAddedEventArgs> h = DataAdded;
            if (h != null) h(this, new DataAddedEventArgs(items.Count - 1));
        }
        public void Clear() { items.Clear(); }
        public bool Contains(T item) { return items.Contains(item); }
        public void CopyTo(T[] array, int arrayIndex) { items.CopyTo(array, arrayIndex); }
        public int IndexOf(T item) { return items.IndexOf(item); }
        public void Insert(int index, T item) { items.Insert(index, item); }
        public bool Remove(T item) { return items.Remove(item); }
        public void RemoveAt(int index) { items.RemoveAt(index); }
        public IEnumerator<T> GetEnumerator() { return items.GetEnumerator(); }
        IEnumerator IEnumerable.GetEnumerator() { return items.GetEnumerator(); }
        int IList.Add(object value) { Add((T)value); return items.Count - 1; }
        bool IList.Contains(object value) { return items.Contains((T)value); }
        int IList.IndexOf(object value) { return items.IndexOf((T)value); }
        void IList.Insert(int index, object value) { items.Insert(index, (T)value); }
        void IList.Remove(object value) { items.Remove((T)value); }
        object IList.this[int index] { get { return items[index]; } set { items[index] = (T)value; } }
        bool IList.IsFixedSize { get { return false; } }
        void ICollection.CopyTo(Array array, int index) { ((ICollection)items).CopyTo(array, index); }
        bool ICollection.IsSynchronized { get { return false; } }
        object ICollection.SyncRoot { get { return items; } }
        public void Dispose() { }
    }

    public sealed class PSDataStreams
    {
        readonly PSDataCollection<ErrorRecord> _Error = new PSDataCollection<ErrorRecord>();
        public PSDataCollection<ErrorRecord> Error { get { return _Error; } }
        readonly PSDataCollection<ProgressRecord> _Progress = new PSDataCollection<ProgressRecord>();
        public PSDataCollection<ProgressRecord> Progress { get { return _Progress; } }
        readonly PSDataCollection<VerboseRecord> _Verbose = new PSDataCollection<VerboseRecord>();
        public PSDataCollection<VerboseRecord> Verbose { get { return _Verbose; } }
        readonly PSDataCollection<DebugRecord> _Debug = new PSDataCollection<DebugRecord>();
        public PSDataCollection<DebugRecord> Debug { get { return _Debug; } }
        readonly PSDataCollection<WarningRecord> _Warning = new PSDataCollection<WarningRecord>();
        public PSDataCollection<WarningRecord> Warning { get { return _Warning; } }
        readonly PSDataCollection<InformationRecord> _Information = new PSDataCollection<InformationRecord>();
        public PSDataCollection<InformationRecord> Information { get { return _Information; } }
        public void ClearStreams() { }
    }

    public enum PSInvocationState { NotStarted = 0, Running = 1, Stopping = 2, Stopped = 3, Completed = 4, Failed = 5, Disconnected = 6 }

    public sealed class PSInvocationStateInfo
    {
        internal PSInvocationState state;
        internal PSInvocationStateInfo(PSInvocationState state) { this.state = state; }
        public PSInvocationState State { get { return state; } }
        public Exception Reason { get { return null; } }
    }

    public sealed class PSInvocationSettings
    {
        public ApartmentState ApartmentState { get; set; }
        public bool AddToHistory { get; set; }
        public bool FlowImpersonationPolicy { get; set; }
        public System.Management.Automation.Host.PSHost Host { get; set; }
    }

    public sealed class PSInvocationStateChangedEventArgs : EventArgs
    {
        public PSInvocationStateInfo InvocationStateInfo { get { return new PSInvocationStateInfo(PSInvocationState.Completed); } }
    }

    sealed class CompletedResult : IAsyncResult
    {
        readonly ManualResetEvent done = new ManualResetEvent(true);
        readonly object state;
        public CompletedResult(object state) { this.state = state; }
        public object AsyncState { get { return state; } }
        public WaitHandle AsyncWaitHandle { get { return done; } }
        public bool CompletedSynchronously { get { return true; } }
        public bool IsCompleted { get { return true; } }
    }

    public sealed class PowerShell : IDisposable
    {
        PSInvocationStateInfo info = new PSInvocationStateInfo(PSInvocationState.NotStarted);
        readonly PSDataStreams streams = new PSDataStreams();
        bool hasScript;

        PowerShell() { }
        public static PowerShell Create() { return new PowerShell(); }
        public static PowerShell Create(System.Management.Automation.Runspaces.InitialSessionState initialSessionState) { return new PowerShell(); }

        public System.Management.Automation.Runspaces.Runspace Runspace { get; set; }
        public PSDataStreams Streams { get { return streams; } }
        public PSInvocationStateInfo InvocationStateInfo { get { return info; } }
        public Guid InstanceId { get { return Guid.Empty; } }
        public bool HadErrors { get { return false; } }
        public bool IsNested { get { return false; } }
        public event EventHandler<PSInvocationStateChangedEventArgs> InvocationStateChanged;

        public PowerShell AddScript(string script) { hasScript = true; return this; }
        public PowerShell AddScript(string script, bool useLocalScope) { hasScript = true; return this; }
        public PowerShell AddCommand(string cmdlet) { return this; }
        public PowerShell AddCommand(string cmdlet, bool useLocalScope) { return this; }
        public PowerShell AddParameter(string parameterName) { return this; }
        public PowerShell AddParameter(string parameterName, object value) { return this; }
        public PowerShell AddArgument(object value) { return this; }
        public PowerShell AddStatement() { return this; }

        void Run()
        {
            if (hasScript)
                Console.Error.WriteLine("wine: System.Management.Automation stand-in: PowerShell script not run");
            info = new PSInvocationStateInfo(PSInvocationState.Completed);
            EventHandler<PSInvocationStateChangedEventArgs> h = InvocationStateChanged;
            if (h != null) h(this, new PSInvocationStateChangedEventArgs());
        }

        IAsyncResult Begin(AsyncCallback callback, object state)
        {
            Run();
            IAsyncResult r = new CompletedResult(state);
            if (callback != null) callback(r);
            return r;
        }

        public Collection<PSObject> Invoke() { Run(); return new Collection<PSObject>(); }
        public Collection<PSObject> Invoke(IEnumerable input) { Run(); return new Collection<PSObject>(); }
        public Collection<PSObject> Invoke(IEnumerable input, PSInvocationSettings settings) { Run(); return new Collection<PSObject>(); }
        public Collection<T> Invoke<T>() { Run(); return new Collection<T>(); }
        public IAsyncResult BeginInvoke() { return Begin(null, null); }
        public IAsyncResult BeginInvoke<T>(PSDataCollection<T> input) { return Begin(null, null); }
        public IAsyncResult BeginInvoke<T>(PSDataCollection<T> input, PSInvocationSettings settings, AsyncCallback callback, object state) { return Begin(callback, state); }
        public IAsyncResult BeginInvoke<TInput, TOutput>(PSDataCollection<TInput> input, PSDataCollection<TOutput> output) { return Begin(null, null); }
        public IAsyncResult BeginInvoke<TInput, TOutput>(PSDataCollection<TInput> input, PSDataCollection<TOutput> output, PSInvocationSettings settings, AsyncCallback callback, object state) { return Begin(callback, state); }
        public PSDataCollection<PSObject> EndInvoke(IAsyncResult asyncResult) { return new PSDataCollection<PSObject>(); }
        public void Stop() { }
        public IAsyncResult BeginStop(AsyncCallback callback, object state) { IAsyncResult r = new CompletedResult(state); if (callback != null) callback(r); return r; }
        public void EndStop(IAsyncResult asyncResult) { }
        public void Dispose() { }
    }

    public sealed class PSCredential
    {
        public PSCredential(string userName, SecureString password) { UserName = userName; Password = password; }
        public string UserName { get; private set; }
        public SecureString Password { get; private set; }
    }

    [Flags] public enum PSCredentialTypes { Generic = 1, Domain = 2, Default = 3 }
    [Flags] public enum PSCredentialUIOptions { None = 0, ValidateUserNameSyntax = 1, AlwaysPrompt = 2, ReadOnlyUserName = 3, Default = 1 }
}

namespace System.Management.Automation.Host
{
    public struct Size
    {
        public Size(int width, int height) : this() { Width = width; Height = height; }
        public int Width { get; set; }
        public int Height { get; set; }
    }

    public struct Coordinates
    {
        public Coordinates(int x, int y) : this() { X = x; Y = y; }
        public int X { get; set; }
        public int Y { get; set; }
    }

    public struct Rectangle
    {
        public Rectangle(int left, int top, int right, int bottom) : this() { Left = left; Top = top; Right = right; Bottom = bottom; }
        public Rectangle(Coordinates upperLeft, Coordinates lowerRight) : this(upperLeft.X, upperLeft.Y, lowerRight.X, lowerRight.Y) { }
        public int Left { get; set; }
        public int Top { get; set; }
        public int Right { get; set; }
        public int Bottom { get; set; }
    }

    public enum BufferCellType { Complete = 0, Leading = 1, Trailing = 2 }

    public struct BufferCell
    {
        public BufferCell(char character, ConsoleColor foreground, ConsoleColor background, BufferCellType bufferCellType) : this()
        { Character = character; ForegroundColor = foreground; BackgroundColor = background; BufferCellType = bufferCellType; }
        public char Character { get; set; }
        public ConsoleColor ForegroundColor { get; set; }
        public ConsoleColor BackgroundColor { get; set; }
        public BufferCellType BufferCellType { get; set; }
    }

    [Flags] public enum ControlKeyStates { RightAltPressed = 1, LeftAltPressed = 2, RightCtrlPressed = 4, LeftCtrlPressed = 8, ShiftPressed = 16, NumLockOn = 32, ScrollLockOn = 64, CapsLockOn = 128, EnhancedKey = 256 }
    [Flags] public enum ReadKeyOptions { AllowCtrlC = 1, NoEcho = 2, IncludeKeyDown = 4, IncludeKeyUp = 8 }

    public struct KeyInfo
    {
        public KeyInfo(int virtualKeyCode, char ch, ControlKeyStates controlKeyState, bool keyDown) : this()
        { VirtualKeyCode = virtualKeyCode; Character = ch; ControlKeyState = controlKeyState; KeyDown = keyDown; }
        public int VirtualKeyCode { get; set; }
        public char Character { get; set; }
        public ControlKeyStates ControlKeyState { get; set; }
        public bool KeyDown { get; set; }
    }

    public sealed class ChoiceDescription
    {
        public ChoiceDescription(string label) { Label = label; }
        public ChoiceDescription(string label, string helpMessage) { Label = label; HelpMessage = helpMessage; }
        public string Label { get; private set; }
        public string HelpMessage { get; set; }
    }

    public class FieldDescription
    {
        public FieldDescription(string name) { Name = name; Label = ""; HelpMessage = ""; ParameterTypeName = "string"; ParameterTypeFullName = "System.String"; }
        public string Name { get; private set; }
        public string Label { get; set; }
        public string HelpMessage { get; set; }
        public bool IsMandatory { get; set; }
        public PSObject DefaultValue { get; set; }
        public string ParameterTypeName { get; private set; }
        public string ParameterTypeFullName { get; private set; }
        public string ParameterAssemblyFullName { get { return ""; } }
        public Collection<Attribute> Attributes { get { return new Collection<Attribute>(); } }
        public void SetParameterType(Type parameterType) { ParameterTypeName = parameterType.Name; ParameterTypeFullName = parameterType.FullName; }
    }

    // The base classes are abstract in PowerShell, but every member here is
    // virtual with a default body, so a host that overrides only some of them
    // still loads.
    public abstract class PSHostRawUserInterface
    {
        protected PSHostRawUserInterface() { }
        public virtual ConsoleColor BackgroundColor { get; set; }
        public virtual Size BufferSize { get; set; }
        public virtual Coordinates CursorPosition { get; set; }
        public virtual int CursorSize { get; set; }
        public virtual ConsoleColor ForegroundColor { get; set; }
        public virtual bool KeyAvailable { get { return false; } }
        public virtual Size MaxPhysicalWindowSize { get { return new Size(120, 50); } }
        public virtual Size MaxWindowSize { get { return new Size(120, 50); } }
        public virtual Coordinates WindowPosition { get; set; }
        public virtual Size WindowSize { get; set; }
        public virtual string WindowTitle { get; set; }
        public virtual void FlushInputBuffer() { }
        public virtual BufferCell[,] GetBufferContents(Rectangle rectangle) { return new BufferCell[0, 0]; }
        public virtual KeyInfo ReadKey(ReadKeyOptions options) { return new KeyInfo(); }
        public KeyInfo ReadKey() { return ReadKey(ReadKeyOptions.IncludeKeyDown); }
        public virtual void ScrollBufferContents(Rectangle source, Coordinates destination, Rectangle clip, BufferCell fill) { }
        public virtual void SetBufferContents(Coordinates origin, BufferCell[,] contents) { }
        public virtual void SetBufferContents(Rectangle rectangle, BufferCell fill) { }
        public virtual int LengthInBufferCells(string str) { return str == null ? 0 : str.Length; }
        public virtual int LengthInBufferCells(char character) { return 1; }
    }

    public abstract class PSHostUserInterface
    {
        protected PSHostUserInterface() { }
        public virtual PSHostRawUserInterface RawUI { get { return null; } }
        public virtual string ReadLine() { return ""; }
        public virtual SecureString ReadLineAsSecureString() { return new SecureString(); }
        public virtual void Write(string value) { }
        public virtual void Write(ConsoleColor foregroundColor, ConsoleColor backgroundColor, string value) { Write(value); }
        public virtual void WriteLine() { WriteLine(""); }
        public virtual void WriteLine(string value) { }
        public virtual void WriteLine(ConsoleColor foregroundColor, ConsoleColor backgroundColor, string value) { WriteLine(value); }
        public virtual void WriteErrorLine(string value) { }
        public virtual void WriteDebugLine(string message) { }
        public virtual void WriteProgress(long sourceId, ProgressRecord record) { }
        public virtual void WriteVerboseLine(string message) { }
        public virtual void WriteWarningLine(string message) { }
        public virtual void WriteInformation(InformationRecord record) { }
        public virtual Dictionary<string, PSObject> Prompt(string caption, string message, Collection<FieldDescription> descriptions) { return new Dictionary<string, PSObject>(); }
        public virtual PSCredential PromptForCredential(string caption, string message, string userName, string targetName) { return null; }
        public virtual PSCredential PromptForCredential(string caption, string message, string userName, string targetName, PSCredentialTypes allowedCredentialTypes, PSCredentialUIOptions options) { return null; }
        public virtual int PromptForChoice(string caption, string message, Collection<ChoiceDescription> choices, int defaultChoice) { return defaultChoice; }
    }

    public abstract class PSHost
    {
        protected PSHost() { }
        public virtual CultureInfo CurrentCulture { get { return CultureInfo.CurrentCulture; } }
        public virtual CultureInfo CurrentUICulture { get { return CultureInfo.CurrentUICulture; } }
        public virtual Guid InstanceId { get { return Guid.Empty; } }
        public virtual string Name { get { return "stand-in"; } }
        public virtual PSObject PrivateData { get { return null; } }
        public virtual PSHostUserInterface UI { get { return null; } }
        public virtual Version Version { get { return new Version(3, 0); } }
        public virtual bool DebuggerEnabled { get; set; }
        public virtual void EnterNestedPrompt() { }
        public virtual void ExitNestedPrompt() { }
        public virtual void NotifyBeginApplication() { }
        public virtual void NotifyEndApplication() { }
        public virtual void SetShouldExit(int exitCode) { }
    }
}

namespace System.Management.Automation.Runspaces
{
    public enum RunspaceState { BeforeOpen = 0, Opening = 1, Opened = 2, Closed = 3, Closing = 4, Broken = 5, Disconnecting = 6, Disconnected = 7, Connecting = 8 }

    public enum PSThreadOptions { Default = 0, UseNewThread = 1, ReuseThread = 2, UseCurrentThread = 3 }

    public class InitialSessionState
    {
        public static InitialSessionState CreateDefault() { return new InitialSessionState(); }
        public static InitialSessionState CreateDefault2() { return new InitialSessionState(); }
        public static InitialSessionState Create() { return new InitialSessionState(); }
        public ApartmentState ApartmentState { get; set; }
        public PSThreadOptions ThreadOptions { get; set; }
    }

    public class SessionStateProxy
    {
        readonly Dictionary<string, object> variables = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase);
        public virtual void SetVariable(string name, object value) { variables[name] = value; }
        public virtual object GetVariable(string name) { object v; return variables.TryGetValue(name, out v) ? v : null; }
        public virtual string Path { get { return Environment.CurrentDirectory; } }
    }

    public class RunspaceStateInfo
    {
        internal RunspaceState state;
        public RunspaceState State { get { return state; } }
        public Exception Reason { get { return null; } }
    }

    public abstract class Runspace : IDisposable
    {
        readonly SessionStateProxy proxy = new SessionStateProxy();
        readonly RunspaceStateInfo stateInfo = new RunspaceStateInfo();
        internal Runspace() { }
        public static Runspace DefaultRunspace { get; set; }
        public ApartmentState ApartmentState { get; set; }
        public PSThreadOptions ThreadOptions { get; set; }
        public SessionStateProxy SessionStateProxy { get { return proxy; } }
        public RunspaceStateInfo RunspaceStateInfo { get { return stateInfo; } }
        public Guid InstanceId { get { return Guid.Empty; } }
        public void Open() { stateInfo.state = RunspaceState.Opened; }
        public void OpenAsync() { Open(); }
        public void Close() { stateInfo.state = RunspaceState.Closed; }
        public void CloseAsync() { Close(); }
        public void Dispose() { Close(); }
    }

    sealed class StandInRunspace : Runspace { }

    public static class RunspaceFactory
    {
        public static Runspace CreateRunspace() { return new StandInRunspace(); }
        public static Runspace CreateRunspace(System.Management.Automation.Host.PSHost host) { return new StandInRunspace(); }
        public static Runspace CreateRunspace(InitialSessionState initialSessionState) { return new StandInRunspace(); }
        public static Runspace CreateRunspace(System.Management.Automation.Host.PSHost host, InitialSessionState initialSessionState) { return new StandInRunspace(); }
    }
}
