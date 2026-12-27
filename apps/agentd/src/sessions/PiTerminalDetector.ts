import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import * as fs from 'node:fs';
import * as path from 'node:path';

const execFileAsync = promisify(execFile);

/**
 * How long the Windows scan may run. It starts PowerShell and compiles a helper: about 1.5 s on an idle machine,
 * more than 5 s on a busy one. A scan that times out answers "unknown", which makes the session read-only (#184).
 */
const WINDOWS_SCAN_TIMEOUT_MS = 15_000;
const PI_CLI = /(?:@earendil-works[\\\\/]pi-coding-agent|pi-coding-agent[\\\\/]dist[\\\\/](?:bundle[\\\\/])?cli\.js)/i;

const RPC_MODE = /(?:^|\s)--mode\s+rpc(?:\s|$)/;
/** Pi sets its process title to this. On macOS and Linux the title replaces the command line, arguments included. */
const PI_TITLE = 'pi';
const TERMINAL_DEVICE = /^\/dev\/(?:tty|pts\/|console)/;

interface PiProcessInfo {
  cwd: string;
  sessionRef?: string;
}

function sessionReference(commandLine: string): string | undefined {
  const match = commandLine.match(/(?:--session(?:=|\s+)|--session-id\s+)(?:"([^"]+)"|(\S+))/i);
  return match?.[1] || match?.[2];
}

function normalize(value: string): string {
  const pathApi = process.platform === 'win32' ? path.win32 : path;
  const resolved = pathApi.resolve(value).replace(/[\\/]+$/, '');
  if (process.platform === 'win32') return resolved.toLowerCase();
  // The system reports a process's folder without symbolic links; the session may hold the linked path.
  try {
    return fs.realpathSync.native(resolved);
  } catch {
    return resolved;
  }
}

function matchesCwd(candidate: string, processCwd: string): boolean {
  return normalize(candidate) === normalize(processCwd);
}

const windowsCwdScript = String.raw`
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Diagnostics;
public static class PiFrameProcessDirectory {
  [StructLayout(LayoutKind.Sequential)] public struct BasicInfo {
    public IntPtr Reserved1; public IntPtr PebBaseAddress; public IntPtr Reserved2a;
    public IntPtr Reserved2b; public IntPtr UniqueProcessId; public IntPtr Reserved3;
  }
  [DllImport("kernel32.dll", SetLastError=true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool ReadProcessMemory(IntPtr process, IntPtr address, byte[] buffer, IntPtr size, out IntPtr read);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
  [DllImport("ntdll.dll")] static extern int NtQueryInformationProcess(IntPtr process, int infoClass, ref BasicInfo info, int length, out int returned);
  static IntPtr ReadPointer(IntPtr process, IntPtr address) {
    byte[] data = new byte[IntPtr.Size]; IntPtr read;
    if (!ReadProcessMemory(process, address, data, (IntPtr)data.Length, out read) || read.ToInt64() != data.Length) return IntPtr.Zero;
    return IntPtr.Size == 8 ? new IntPtr(BitConverter.ToInt64(data, 0)) : new IntPtr(BitConverter.ToInt32(data, 0));
  }
  public static string Read(int pid) {
    IntPtr process = OpenProcess(0x0410, false, pid);
    if (process == IntPtr.Zero) return null;
    try {
      BasicInfo info = new BasicInfo(); int returned;
      if (NtQueryInformationProcess(process, 0, ref info, Marshal.SizeOf(typeof(BasicInfo)), out returned) != 0) return null;
      IntPtr parameters = ReadPointer(process, IntPtr.Add(info.PebBaseAddress, IntPtr.Size * 4));
      if (parameters == IntPtr.Zero) return null;
      int directoryOffset = IntPtr.Size == 8 ? 0x38 : 0x24;
      byte[] unicode = new byte[IntPtr.Size == 8 ? 16 : 8]; IntPtr read;
      if (!ReadProcessMemory(process, IntPtr.Add(parameters, directoryOffset), unicode, (IntPtr)unicode.Length, out read)) return null;
      int length = BitConverter.ToUInt16(unicode, 0);
      if (length <= 0 || length > 32766) return null;
      IntPtr buffer = IntPtr.Size == 8 ? new IntPtr(BitConverter.ToInt64(unicode, 8)) : new IntPtr(BitConverter.ToInt32(unicode, 4));
      byte[] text = new byte[length];
      if (!ReadProcessMemory(process, buffer, text, (IntPtr)length, out read) || read.ToInt64() != length) return null;
      return Encoding.Unicode.GetString(text);
    } finally { CloseHandle(process); }
  }
}`;

function isRunning(pid: number): boolean {
  try {
    process.kill(pid, 0);
    return true;
  } catch (error) {
    // Another user's process answers EPERM.
    return (error as NodeJS.ErrnoException).code !== 'ESRCH';
  }
}

interface ScannedProcess {
  pid: number;
  cwd: string | null;
  commandLine: string;
}

/**
 * The Pi processes of a Windows scan, or null when the folder of one that still runs is unknown. One that ended while
 * the scan read it, such as the daemon's own `pi --version`, owns no session.
 */
export function readPiProcesses(scanned: ScannedProcess[], running = isRunning): PiProcessInfo[] | null {
  const result: PiProcessInfo[] = [];
  for (const { pid, cwd, commandLine } of scanned) {
    if (cwd) result.push({ cwd, sessionRef: sessionReference(commandLine) });
    else if (running(pid)) return null;
  }
  return result;
}

async function windowsPiProcesses(): Promise<PiProcessInfo[] | null> {
  const encodedScript = Buffer.from(
    `
$ErrorActionPreference = 'Stop'
$candidates = @(Get-CimInstance Win32_Process -Filter "Name = 'node.exe' OR Name = 'pi.exe' OR Name = 'node' OR Name = 'pi'" | Where-Object {
  $_.Name -match '^(node|pi)(\.exe)?$' -and $_.CommandLine -and
  $_.CommandLine -like '*pi-coding-agent*' -and
  $_.CommandLine -notlike '*--mode rpc*'
})
# Avoid compiling the directory reader when no interactive Pi process exists.
if ($candidates.Count -eq 0) { Write-Output '[]'; exit 0 }
Add-Type -TypeDefinition @'
${windowsCwdScript}
'@
$items = @($candidates | ForEach-Object {
  $directory = [PiFrameProcessDirectory]::Read([int]$_.ProcessId)
  [PSCustomObject]@{ pid = [int]$_.ProcessId; cwd = $directory; commandLine = $_.CommandLine }
})
ConvertTo-Json -InputObject $items -Compress
`,
    'utf16le'
  ).toString('base64');
  try {
    const { stdout } = await execFileAsync(
      'powershell.exe',
      ['-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', encodedScript],
      { timeout: WINDOWS_SCAN_TIMEOUT_MS, windowsHide: true, maxBuffer: 1024 * 1024 }
    );
    const parsed = JSON.parse(stdout.trim() || '[]') as ScannedProcess | ScannedProcess[];
    return readPiProcesses(Array.isArray(parsed) ? parsed : [parsed]);
  } catch {
    return null;
  }
}

/**
 * Whether a macOS or Linux process is a Pi that a person runs. A renamed Pi no longer shows `--mode rpc`, so its
 * standard input decides: a terminal for a person, a pipe for a worker of a daemon.
 */
export function isInteractivePi(commandLine: string, stdin: string | null): boolean {
  if (commandLine.trim() === PI_TITLE) return stdin !== null && TERMINAL_DEVICE.test(stdin);
  return PI_CLI.test(commandLine) && !RPC_MODE.test(commandLine);
}

/** The folder and standard input in the output of `lsof -d cwd,0 -Fn`: an `f` line names what the next `n` line is. */
export function readLsof(output: string): { cwd: string | null; stdin: string | null } {
  const names = new Map<string, string>();
  let descriptor = '';
  for (const line of output.split(/\r?\n/)) {
    if (line.startsWith('f')) descriptor = line.slice(1);
    else if (line.startsWith('n')) names.set(descriptor, line.slice(1));
  }
  return { cwd: names.get('cwd') ?? null, stdin: names.get('0') ?? null };
}

function linuxStdin(pid: string): string | null {
  try {
    return fs.readlinkSync(`/proc/${pid}/fd/0`);
  } catch {
    return null;
  }
}

async function linuxPiProcesses(): Promise<PiProcessInfo[] | null> {
  try {
    const processes = fs.readdirSync('/proc').filter((name) => /^\d+$/.test(name));
    const result: PiProcessInfo[] = [];
    for (const pid of processes) {
      try {
        const args = fs.readFileSync(`/proc/${pid}/cmdline`, 'utf8').split('\0');
        const commandLine = args.join(' ');
        if (!isInteractivePi(commandLine, linuxStdin(pid))) continue;
        const sessionIndex = args.findIndex((arg) => arg === '--session' || arg === '--session-id');
        const sessionRef = sessionIndex >= 0 ? args[sessionIndex + 1] : undefined;
        result.push({ cwd: fs.realpathSync(`/proc/${pid}/cwd`), sessionRef });
      } catch {
        /* Processes can exit while the list is scanned. */
      }
    }
    return result;
  } catch {
    return null;
  }
}

async function macPiProcesses(): Promise<PiProcessInfo[] | null> {
  try {
    // Only this user's processes: lsof cannot read the others, and they cannot write this user's sessions.
    const { stdout } = await execFileAsync('ps', ['-xo', 'pid=,args='], {
      timeout: 5000,
      windowsHide: true,
      maxBuffer: 4 * 1024 * 1024
    });
    const candidates = stdout.split(/\r?\n/).flatMap((line) => {
      const [, pid = '', args = ''] = line.trim().match(/^(\d+)\s+(.*)$/) ?? [];
      return args.trim() === PI_TITLE || isInteractivePi(args, null) ? [{ pid, args }] : [];
    });
    const scanned = await Promise.all(
      candidates.map(async ({ pid, args }) => {
        const { cwd, stdin } = await execFileAsync('lsof', ['-a', '-p', pid, '-d', 'cwd,0', '-Fn'], {
          timeout: 3000,
          windowsHide: true,
          maxBuffer: 64 * 1024
        }).then(
          (result) => readLsof(result.stdout),
          () => ({ cwd: null, stdin: null })
        );
        return { pid: Number(pid), cwd, commandLine: args, stdin };
      })
    );
    // One whose folder could not be read stays in: readPiProcesses drops it if it ended, else answers "unknown".
    return readPiProcesses(scanned.filter((item) => !item.cwd || isInteractivePi(item.commandLine, item.stdin)));
  } catch {
    return null;
  }
}

const SCAN_REUSE_MS = 2000;

/** A process scan shared by the checks that run close together, with a way to drop the remembered result. */
export interface SharedProcessScan<T> {
  scan(): Promise<T | null>;
  forget(): void;
}

/**
 * Checks that run while a scan is in flight share it, and a scan finished less than `reuseMs` ago is
 * reused. On Windows a scan starts PowerShell and may compile a helper. Opening a session and starting
 * its worker both check ownership.
 * shortcut: a terminal started on the same session within `reuseMs` of a check is missed by that check.
 */
export function sharedProcessScan<T>(
  run: () => Promise<T | null>,
  reuseMs = SCAN_REUSE_MS,
  now: () => number = Date.now
): SharedProcessScan<T> {
  let inFlight: Promise<T | null> | null = null;
  let last: { at: number; result: T | null } | null = null;
  return {
    scan() {
      if (inFlight) return inFlight;
      if (last && now() - last.at < reuseMs) return Promise.resolve(last.result);
      inFlight = run()
        .then((value) => {
          // A failed scan means "unknown", not "no terminal": the next check scans again (#184).
          last = value === null ? null : { at: now(), result: value };
          return value;
        })
        .finally(() => {
          inFlight = null;
        });
      return inFlight;
    },
    forget() {
      last = null;
    }
  };
}

const piProcessScan = sharedProcessScan<PiProcessInfo[]>(() =>
  process.platform === 'win32'
    ? windowsPiProcesses()
    : process.platform === 'darwin'
      ? macPiProcesses()
      : process.platform === 'linux'
        ? linuxPiProcesses()
        : Promise.resolve(null)
);

export function forgetLastPiProcessScanForTesting(): void {
  piProcessScan.forget();
}

function scanPiProcesses(): Promise<PiProcessInfo[] | null> {
  return piProcessScan.scan();
}

/** True means this session is explicitly open. Null means Pi is open in this project, but session identity is unknown. */
export async function hasInteractivePiInCwd(
  cwd: string,
  sessionFile?: string | null,
  sessionId?: string
): Promise<boolean | null> {
  const processes = await scanPiProcesses();
  if (processes === null) return null;
  let ambiguous = false;
  for (const process of processes) {
    if (!matchesCwd(cwd, process.cwd)) continue;
    if (!process.sessionRef) {
      ambiguous = true;
      continue;
    }
    const ref = process.sessionRef;
    const parsedId = path.basename(ref).match(/(?:^|_)([0-9a-f]{8}-[0-9a-f-]{27,})\.jsonl$/i)?.[1];
    if (
      ref === sessionId ||
      (sessionFile && normalize(ref) === normalize(sessionFile)) ||
      (sessionId && (path.basename(ref) === sessionId || parsedId === sessionId))
    )
      return true;
  }
  return ambiguous ? null : false;
}
