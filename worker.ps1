using namespace System.Windows.Automation
using namespace System.Windows.Automation.Text
$ErrorActionPreference = 'Stop'
$encoding = [Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $encoding
[Console]::OutputEncoding = $encoding
function Reply($data) { [Console]::Out.WriteLine((ConvertTo-Json -InputObject $data -Depth 10 -Compress)); [Console]::Out.Flush() }
function Reason($e) { $e.GetBaseException().Message -replace '[\r\n]+',' ' }
try {
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms, WindowsBase, UIAutomationClient, UIAutomationTypes
    Add-Type -ReferencedAssemblies 'System.Drawing.dll','System.Windows.Forms.dll' -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
public static class Desk {
    [StructLayout(LayoutKind.Sequential)] struct R { public int l,t,r,b; }
    [StructLayout(LayoutKind.Sequential)] struct P { public int x,y; }
    [StructLayout(LayoutKind.Sequential)] struct Key { public ushort vk,scan; public uint flags,time; public UIntPtr extra; }
    [StructLayout(LayoutKind.Sequential)] struct Mouse { public int x,y; public uint data,flags,time; public UIntPtr extra; }
    [StructLayout(LayoutKind.Explicit)] struct Payload { [FieldOffset(0)] public Key key; [FieldOffset(0)] public Mouse mouse; }
    [StructLayout(LayoutKind.Sequential)] struct Input { public uint type; public Payload data; }
    delegate bool Visit(IntPtr w, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(Visit visit,IntPtr data);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr w);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr w,StringBuilder text,int size);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr w);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr w);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr w);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr w);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr w,int command);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr w,IntPtr after,int x,int y,int width,int height,uint flags);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr w,out R rect);
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out P p);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(P p);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(P p,uint flags);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr w,uint flags);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr extra);
    [DllImport("user32.dll")] static extern uint SendInput(uint count,Input[] inputs,int size);
    public static string Title(IntPtr w) { var s=new StringBuilder(512); GetWindowText(w,s,s.Capacity); return s.ToString(); }
    public static IntPtr[] Windows() {
        var rows=new List<IntPtr>();
        if(!EnumWindows((w,data)=>{if(IsWindowVisible(w)&&Title(w).Length>0) rows.Add(w); return true;},IntPtr.Zero)) throw new InvalidOperationException("EnumWindows failed");
        return rows.ToArray();
    }
    public static Rectangle Rect(IntPtr w) { R r; if(!GetWindowRect(w,out r)) throw new InvalidOperationException("GetWindowRect failed"); return Rectangle.FromLTRB(r.l,r.t,r.r,r.b); }
    public static void Capture(string path,Rectangle r) {
        using(var bitmap=new Bitmap(r.Width,r.Height,PixelFormat.Format24bppRgb)) {
            using(var g=Graphics.FromImage(bitmap)) g.CopyFromScreen(r.Location,Point.Empty,r.Size,CopyPixelOperation.SourceCopy);
            using(var stream=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None)) bitmap.Save(stream,ImageFormat.Png);
        }
    }
    // Verify that the recognized pixels are still visible at the proposed click point.
    public static bool MatchesPixels(string path,Rectangle screen,Rectangle image) {
        using(var saved=new Bitmap(path))
        using(var current=new Bitmap(screen.Width,screen.Height,PixelFormat.Format24bppRgb)) {
            using(var g=Graphics.FromImage(current)) g.CopyFromScreen(screen.Location,Point.Empty,screen.Size,CopyPixelOperation.SourceCopy);
            for(int y=0;y<image.Height;y++) for(int x=0;x<image.Width;x++) {
                if((saved.GetPixel(image.X+x,image.Y+y).ToArgb() & 0xFFFFFF)!=(current.GetPixel(x,y).ToArgb() & 0xFFFFFF)) return false;
            }
            return true;
        }
    }
    public static bool Click(int x,int y,IntPtr target) {
        var point=new P{x=x,y=y};
        var hit=GetAncestor(WindowFromPoint(point),2);
        if(hit==IntPtr.Zero||(target!=IntPtr.Zero&&hit!=target)||!SetCursorPos(x,y)) return false;
        P actual;
        if(!GetCursorPos(out actual)||actual.x!=x||actual.y!=y||GetAncestor(WindowFromPoint(actual),2)!=hit) return false;
        mouse_event(2,0,0,0,UIntPtr.Zero); mouse_event(4,0,0,0,UIntPtr.Zero);
        return true;
    }
    static void CheckDragPoint(P p,IntPtr target) {
        if(MonitorFromPoint(p,0)==IntPtr.Zero) throw new InvalidOperationException("拖拽坐标越界：路径必须位于实际显示器内");
        if(target!=IntPtr.Zero && (!IsWindow(target) || GetAncestor(WindowFromPoint(p),2)!=target))
            throw new InvalidOperationException("拖拽路径不在指定 HWND 上，或目标被遮挡 / 已关闭");
    }
    static void MoveDragCursor(P p,IntPtr target) {
        if(!IsWindow(GetForegroundWindow())) throw new InvalidOperationException("无前台窗口");
        CheckDragPoint(p,target);
        P actual;
        if(!SetCursorPos(p.x,p.y) || !GetCursorPos(out actual) || actual.x!=p.x || actual.y!=p.y)
            throw new InvalidOperationException("鼠标未能到达指定坐标（鼠标受限或位置已变化）");
        CheckDragPoint(actual,target);
    }
    public static void Drag(int fromX,int fromY,int toX,int toY,int durationMs,int steps,IntPtr target) {
        if(!IsWindow(GetForegroundWindow())) throw new InvalidOperationException("无前台窗口");
        var start=new P{x=fromX,y=fromY};
        var end=new P{x=toX,y=toY};
        CheckDragPoint(start,IntPtr.Zero);
        CheckDragPoint(end,IntPtr.Zero);
        var path=new P[steps+1];
        // Validate both endpoints and every planned move before injecting a button event.
        for(int i=0;i<=steps;i++) {
            path[i]=new P{x=(int)Math.Round(fromX+(toX-(double)fromX)*i/steps),y=(int)Math.Round(fromY+(toY-(double)fromY)*i/steps)};
            CheckDragPoint(path[i],target);
        }
        MoveDragCursor(path[0],target);
        if((GetAsyncKeyState(1)&0x8000)!=0) throw new InvalidOperationException("鼠标左键已被按住，未开始拖拽");
        mouse_event(2,0,0,0,UIntPtr.Zero);
        try {
            for(int i=1;i<=steps;i++) {
                MoveDragCursor(path[i],target);
                // Distribute fractional milliseconds without truncating the total.
                Thread.Sleep(durationMs*i/steps-durationMs*(i-1)/steps);
            }
        } finally { mouse_event(4,0,0,0,UIntPtr.Zero); }
    }
    public static bool Wheel(int x,int y,int delta,IntPtr target) {
        var point=new P{x=x,y=y};
        if(target==IntPtr.Zero || GetForegroundWindow()!=target || GetAncestor(WindowFromPoint(point),2)!=target) return false;
        if(!SetCursorPos(x,y)) return false;
        P actual;
        if(!GetCursorPos(out actual) || actual.x!=x || actual.y!=y || GetAncestor(WindowFromPoint(actual),2)!=target || GetForegroundWindow()!=target) return false;
        mouse_event(0x0800,0,0,unchecked((uint)delta),UIntPtr.Zero);
        return true;
    }
    static Input KeyInput(ushort vk,bool up) {
        // Windows keys, navigation and right-side modifier keys require KEYEVENTF_EXTENDEDKEY.
        uint flags=(vk==0x5b || vk==0x5c || (vk>=0x21 && vk<=0x2e && vk!=0x29 && vk!=0x2a && vk!=0x2b && vk!=0x2c)) ? 1u : 0u;
        if(up) flags|=2;
        return new Input{type=1,data=new Payload{key=new Key{vk=vk,flags=flags}}};
    }
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
    public static int Chord(ushort[] keys,IntPtr target) {
        int n=keys.Length;
        var inputs=new Input[n*2];
        for(int i=0;i<n;i++) { inputs[i]=KeyInput(keys[i],false); inputs[n*2-1-i]=KeyInput(keys[i],true); }
        foreach(int vk in new int[]{0x10,0x11,0x12,0x5b,0x5c,keys[n-1]}) if((GetAsyncKeyState(vk)&0x8000)!=0) return -2;
        if(GetForegroundWindow()!=target) return -1;
        int size=Marshal.SizeOf(typeof(Input));
        int sent=(int)SendInput((uint)inputs.Length,inputs,size);
        // If only a prefix was accepted, release just the keys from that prefix still down.
        int held=sent<=n ? sent : 2*n-sent;
        if(held>0) {
            var release=new Input[held];
            for(int i=0;i<held;i++) release[i]=KeyInput(keys[held-1-i],true);
            SendInput((uint)held,release,size);
        }
        return sent;
    }
    public sealed class Balloon : IDisposable {
        readonly System.Threading.ManualResetEvent ready=new System.Threading.ManualResetEvent(false);
        readonly System.Threading.ManualResetEvent stop=new System.Threading.ManualResetEvent(false);
        readonly Thread thread;
        public volatile bool Shown;
        public volatile string Error;
        public Balloon(string title,string text) {
            thread=new Thread(()=>Run(title,text)); thread.IsBackground=true;
            thread.SetApartmentState(ApartmentState.STA); thread.Start();
        }
        void Run(string title,string text) {
            try {
                using(var icon=new NotifyIcon()) {
                    icon.Icon=SystemIcons.Information; icon.Text="Desktop Windows";
                    icon.BalloonTipTitle=title; icon.BalloonTipText=text; icon.BalloonTipIcon=ToolTipIcon.Info;
                    icon.BalloonTipShown+=(s,e)=>{Shown=true; ready.Set();};
                    icon.Visible=true; icon.ShowBalloonTip(5000);
                    var timer=System.Diagnostics.Stopwatch.StartNew();
                    do { Application.DoEvents(); } while(timer.ElapsedMilliseconds<10000 && !stop.WaitOne(25));
                }
            } catch(Exception e) { Error=e.GetBaseException().Message; }
            finally { ready.Set(); }
        }
        public void Observe() { ready.WaitOne(1500); }
        public void Dispose() { stop.Set(); if(thread.Join(500)) { ready.Dispose(); stop.Dispose(); } }
    }
    public static uint Type(string text) {
        var inputs=new Input[text.Length*2];
        for(int i=0;i<text.Length;i++) {
            var key=new Key{scan=text[i],flags=4};
            inputs[2*i]=new Input{type=1,data=new Payload{key=key}};
            key.flags|=2;
            inputs[2*i+1]=new Input{type=1,data=new Payload{key=key}};
        }
        return SendInput((uint)inputs.Length,inputs,Marshal.SizeOf(typeof(Input)));
    }
}
'@
    try { [void][Desk]::SetThreadDpiAwarenessContext([IntPtr](-4)) } catch { } # fallback on older Windows
} catch { Reply @{v=1;type='log';level='warn';message=('桌面 worker 启动失败：' + (Reason $_.Exception))}; exit 1 }

function Handle($p,[bool]$defaultForeground=$true) {
    if ($null -ne $p.hwnd) {
        if ([string]$p.hwnd -notmatch '^\d{1,18}$' -or [long]$p.hwnd -le 0) { throw 'hwnd 必须为十进制正整数字符串' }
        $h=[IntPtr]([long]$p.hwnd)
    } elseif ($p.title) {
        $h=[Desk]::FindWindow($null,[string]$p.title)
        $same=@([Desk]::Windows() | Where-Object { [Desk]::Title($_) -ieq $p.title })
        if ($same.Count -gt 1) { throw '多个窗口同名，请提供 hwnd' }
        if ($same.Count -eq 1) { $h=$same[0] }
    } elseif ($defaultForeground) { $h=[Desk]::GetForegroundWindow() }
    else { throw '请提供 hwnd 或精确 title' }
    if (-not [Desk]::IsWindow($h)) { throw '无活动窗口，或目标已关闭 / 不可访问' }
    return $h
}
function Rect-Data($r) {
    if ($r.IsEmpty -or [double]::IsInfinity($r.Left)) { return $null }
    return [ordered]@{left=$r.Left;top=$r.Top;right=$r.Right;bottom=$r.Bottom;width=$r.Width;height=$r.Height}
}
function Window-Data([IntPtr]$h) { return @{hwnd=[string]$h.ToInt64();title=[Desk]::Title($h);foreground=($h -eq [Desk]::GetForegroundWindow())} }
function Element-Data($el) {
    $c=$el.Current
    return [ordered]@{AutomationId=$c.AutomationId;Name=$c.Name;ControlType=$c.ControlType.ProgrammaticName;BoundingRectangle=(Rect-Data $c.BoundingRectangle);IsInvokePatternAvailable=[bool]$el.GetCurrentPropertyValue([AutomationElement]::IsInvokePatternAvailableProperty)}
}
function Find-Elements($p) {
    $root=[AutomationElement]::FromHandle((Handle $p))
    $condition=[Condition]::TrueCondition
    if ($p.automationId) { $condition=[PropertyCondition]::new([AutomationElement]::AutomationIdProperty,[string]$p.automationId) }
    if ($p.name) {
        $byName=[PropertyCondition]::new([AutomationElement]::NameProperty,[string]$p.name)
        if ($p.automationId) { $condition=[AndCondition]::new([Condition[]]@($condition,$byName)) } else { $condition=$byName }
    }
    return ,($root.FindAll([TreeScope]::Subtree,$condition))
}
function Require-Selector($id,$name) {
    if (($null -ne $id -and ($id -isnot [string] -or -not $id.Trim())) -or ($null -ne $name -and ($name -isnot [string] -or -not $name.Trim())) -or (-not $id -and -not $name)) { throw '需要非空字符串 automationId 或精确 name' }
}
function Unique-Element($p) {
    Require-Selector $p.automationId $p.name
    $all=Find-Elements $p
    if ($all.Count -ne 1) { throw "匹配到 $($all.Count) 个元素，操作要求唯一目标" }
    return $all[0]
}
function Element-Value($el) {
    $pattern=$null
    if ($el.Current.IsPassword) { throw '不读取密码控件的值' }
    if ($el.TryGetCurrentPattern([ValuePattern]::Pattern,[ref]$pattern)) { return $pattern.Current.Value }
    if ($el.TryGetCurrentPattern([RangeValuePattern]::Pattern,[ref]$pattern)) { return $pattern.Current.Value }
    throw '目标不支持 ValuePattern 或 RangeValuePattern'
}
function Add-ElementState($row,$el) {
    $pattern=$null
    if ($el.TryGetCurrentPattern([ScrollPattern]::Pattern,[ref]$pattern)) {
        $s=$pattern.Current
        $row.scroll=@{horizontalPercent=$s.HorizontalScrollPercent;verticalPercent=$s.VerticalScrollPercent;verticallyScrollable=$s.VerticallyScrollable}
    }
    if ($el.TryGetCurrentPattern([RangeValuePattern]::Pattern,[ref]$pattern)) {
        $s=$pattern.Current
        $row.range=@{value=$s.Value;minimum=$s.Minimum;maximum=$s.Maximum}
    }
    if ($el.TryGetCurrentPattern([SelectionItemPattern]::Pattern,[ref]$pattern)) { $row.isSelected=$pattern.Current.IsSelected }
    if (-not $el.Current.IsPassword) {
        if ($el.TryGetCurrentPattern([ValuePattern]::Pattern,[ref]$pattern)) { $row.value=$pattern.Current.Value.Substring(0,[Math]::Min(1024,$pattern.Current.Value.Length)) }
        if ($el.TryGetCurrentPattern([TextPattern]::Pattern,[ref]$pattern) -and $pattern.SupportedTextSelection -ne [SupportedTextSelection]::None) {
            $row.selection=@(foreach ($r in $pattern.GetSelection()) {
                $text=$r.GetText(257)
                @{text=$text.Substring(0,[Math]::Min(256,$text.Length));truncated=($text.Length -gt 256);wholeDocument=($r.CompareEndpoints([TextPatternRangeEndpoint]::Start,$pattern.DocumentRange,[TextPatternRangeEndpoint]::Start) -eq 0 -and $r.CompareEndpoints([TextPatternRangeEndpoint]::End,$pattern.DocumentRange,[TextPatternRangeEndpoint]::End) -eq 0)}
            })
        }
    }
}
function Wait-Element([IntPtr]$h,[string]$target) {
    if (-not [Desk]::IsWindow($h)) { return $null }
    $root=[AutomationElement]::FromHandle($h)
    foreach ($prop in @([AutomationElement]::AutomationIdProperty,[AutomationElement]::NameProperty)) {
        $all=$root.FindAll([TreeScope]::Subtree,[PropertyCondition]::new($prop,$target))
        if ($all.Count -gt 1) { throw '等待目标匹配多个元素，请使用唯一 AutomationId' }
        if ($all.Count -eq 1) { return $all[0] }
    }
    return $null
}
function Wait-Desktop($p) {
    $mode=$p.condition
    if ($mode -notin @('window_appears','element_appears','element_disappears','value_changes')) { throw 'condition 不支持' }
    if ($p.target -isnot [string] -or -not $p.target.Trim()) { throw 'target 需要非空字符串' }
    $timeout=5000; $interval=200
    if ($null -ne $p.timeoutMs) {
        if ($p.timeoutMs -isnot [int] -or $p.timeoutMs -lt 1 -or $p.timeoutMs -gt 60000) { throw 'timeoutMs 必须为 1–60000 的整数' }
        $timeout=$p.timeoutMs
    }
    if ($null -ne $p.intervalMs) {
        if ($p.intervalMs -isnot [int] -or $p.intervalMs -lt 1 -or $p.intervalMs -gt 60000) { throw 'intervalMs 必须为 1–60000 的整数' }
        $interval=$p.intervalMs
    }
    $h=[IntPtr]::Zero
    if ($mode -ne 'window_appears') {
        if ($null -ne $p.hwnd -or $p.title) { $h=Handle $p $false }
        else { $h=[Desk]::GetForegroundWindow() }
    }
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $baselineKnown=$false; $found=$null
    do {
        try {
            $complete=$false
            if ($mode -eq 'window_appears') {
                $windows=@([Desk]::Windows() | Where-Object { [Desk]::Title($_) -ieq $p.target })
                if ($windows.Count -gt 1) { throw '等待目标匹配多个同名窗口' }
                if ($windows.Count -eq 1) { $found=Window-Data $windows[0]; $complete=$true }
            } else {
                # Pin the supplied or initial foreground window; only use new foregrounds if none existed at entry.
                if ($h -eq [IntPtr]::Zero) { $h=[Desk]::GetForegroundWindow() }
                $el=Wait-Element $h $p.target
                if ($mode -eq 'element_disappears') { $complete=($null -eq $el) }
                elseif ($null -ne $el) {
                    if ($mode -eq 'element_appears') { $found=Element-Data $el; $complete=$true }
                    else {
                        $current=Element-Value $el
                        if (-not $baselineKnown) { $baseline=$current; $baselineKnown=$true }
                        elseif (-not [object]::Equals($current,$baseline)) {
                            $found=Element-Data $el
                            $found.value=$current
                            $complete=$true
                        }
                    }
                }
            }
            if ($complete -and $clock.ElapsedMilliseconds -le $timeout) { return @{ok=$true;waitedMs=$clock.ElapsedMilliseconds;found=$found} }
        } catch [ElementNotAvailableException] { } # UIA provider destroyed the element mid-poll
        $left=$timeout-$clock.ElapsedMilliseconds
        if ($left -gt 0) { Start-Sleep -Milliseconds ([Math]::Min($interval,$left)) }
    } while ($clock.ElapsedMilliseconds -lt $timeout)
    return @{ok=$false;error='timeout';waitedMs=$clock.ElapsedMilliseconds;found=$null}
}
function Key-Codes($keys) {
    if ($keys -isnot [string] -or -not $keys.Trim() -or $keys.Length -gt 80) { throw 'keys 需要非空组合键，例如 ctrl+c、alt+tab 或 f5' }
    $mods=@{ctrl=0x11;alt=0x12;shift=0x10;win=0x5b}
    $aliases=@{control='ctrl';windows='win';return='enter';esc='escape';del='delete';ins='insert';pgup='pageup';pgdn='pagedown'}
    $special=@{enter=0x0d;tab=9;escape=0x1b;space=0x20;backspace=8;delete=0x2e;insert=0x2d;home=0x24;end=0x23;pageup=0x21;pagedown=0x22;left=0x25;up=0x26;right=0x27;down=0x28}
    $parts=@($keys.Split('+') | ForEach-Object { $k=$_.Trim().ToLowerInvariant(); if ($aliases.ContainsKey($k)) {$aliases[$k]} else {$k} })
    if ($parts.Count -gt 5) { throw '组合键最多四个修饰键和一个主键' }
    $codes=[Collections.Generic.List[UInt16]]::new()
    for ($i=0;$i -lt $parts.Count-1;$i++) {
        $k=$parts[$i]
        if (-not $mods.ContainsKey($k) -or $codes.Contains([UInt16]$mods[$k])) { throw '主键必须放在最后，修饰键不得重复' }
        $codes.Add([UInt16]$mods[$k])
    }
    $main=$parts[-1]
    if ($main -cmatch '^[a-z0-9]$') { $codes.Add([UInt16][char]$main.ToUpperInvariant()) }
    elseif ($main -cmatch '^f([1-9]|1[0-9]|2[0-4])$') { $codes.Add([UInt16](0x6f+[int]$Matches[1])) }
    elseif ($special.ContainsKey($main)) { $codes.Add([UInt16]$special[$main]) }
    else { throw '未知主键；支持 A–Z、0–9、F1–F24、Enter、Tab、方向键等' }
    return ,($codes.ToArray())
}
function Clipboard-Desktop($p) {
    if ($p.action -notin @('read','write')) { throw 'action 仅支持 read、write' }
    if ($p.action -eq 'write' -and ($p.text -isnot [string] -or $p.text.Length -gt 100000 -or $p.text.Contains([char]0))) { throw 'text 必须是字符串，最多 100000 个 UTF-16 单元且不可含 NUL' }
    if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') { throw '剪贴板需要 STA；请使用插件清单的启动参数' }
    for ($i=0;$i -lt 5;$i++) {
        try {
            if ($p.action -eq 'write') {
                if ($p.text.Length -eq 0) { [Windows.Forms.Clipboard]::Clear() }
                else { [Windows.Forms.Clipboard]::SetText($p.text,[Windows.Forms.TextDataFormat]::UnicodeText) }
            }
            $text=[Windows.Forms.Clipboard]::GetText([Windows.Forms.TextDataFormat]::UnicodeText)
            if ($p.action -eq 'write' -and $text -cne $p.text) { throw '剪贴板写入后读回不一致' }
            if ($text.Length -gt 100000) { throw '剪贴板文字超过 100000 个 UTF-16 单元，未返回' }
            return @{action=$p.action;text=$text}
        } catch [Runtime.InteropServices.ExternalException] {
            if ($i -eq 4) { throw '无法访问剪贴板（可能正被另一应用占用）' }
            Start-Sleep -Milliseconds 50
        }
    }
}
function Select-Desktop($p) {
    $hasName=$null -ne $p.itemName
    if ($hasName -eq ($null -ne $p.itemIndex)) { throw '请且仅提供 itemName 或 itemIndex' }
    if ($hasName -and ($p.itemName -isnot [string] -or -not $p.itemName.Trim())) { throw 'itemName 需要非空字符串' }
    if (-not $hasName -and ($p.itemIndex -isnot [int] -or $p.itemIndex -lt 0)) { throw 'itemIndex 需要从 0 开始的整数' }
    $parent=Unique-Element @{hwnd=$p.hwnd;title=$p.title;automationId=$p.parentId;name=$p.parentName}
    $available=[PropertyCondition]::new([AutomationElement]::IsSelectionItemPatternAvailableProperty,$true)
    $container=$null
    $parentIsContainer=$parent.TryGetCurrentPattern([SelectionPattern]::Pattern,[ref]$container)
    $candidates=@(foreach ($el in $parent.FindAll([TreeScope]::Descendants,$available)) {
        $pat=$null
        if ($el.TryGetCurrentPattern([SelectionItemPattern]::Pattern,[ref]$pat)) {
            if ($parentIsContainer -and -not [Automation]::Compare($parent,$pat.Current.SelectionContainer)) { continue }
            @{element=$el;pattern=$pat}
        }
    })
    if ($hasName) {
        $rows=@($candidates | Where-Object { $_.element.Current.Name -ceq $p.itemName })
        if ($rows.Count -ne 1) { throw "匹配到 $($rows.Count) 个可选项目（折叠或虚拟化项目需要先显示）" }
        $target=$rows[0]
    } else {
        if ($p.itemIndex -ge $candidates.Count) { throw "itemIndex 超界（当前可枚举项目数 $($candidates.Count)）" }
        $target=$candidates[$p.itemIndex]
    }
    $target.pattern.Select()
    for ($i=0;$i -lt 10 -and -not $target.pattern.Current.IsSelected;$i++) { Start-Sleep -Milliseconds 25 }
    if (-not $target.pattern.Current.IsSelected) { throw 'UIA 操作后未读到选中状态' }
    return @{parent=(Element-Data $parent);element=(Element-Data $target.element);isSelected=$true}
}
function Foreground-Rect([IntPtr]$h) {
    if ($h -ne [Desk]::GetForegroundWindow() -or [Desk]::IsIconic($h)) { throw '目标窗口不在前台或已最小化' }
    return [Drawing.Rectangle]::Intersect([Desk]::Rect($h),[Windows.Forms.SystemInformation]::VirtualScreen)
}
function Save-DesktopScreenshot($p,$r) {
    if ($r.Width -lt 1 -or $r.Height -lt 1) { throw '无可见屏幕区域' }
    if ($p.path) {
        if ([string]$p.path -notmatch '^[A-Za-z]:[\\/]') { throw 'path 必须是本地绝对路径' }
        $path=[IO.Path]::GetFullPath($p.path)
        if ([IO.Path]::GetExtension($path) -ine '.png') { throw 'path 必须以 .png 结尾' }
    } else {
        $folder=Join-Path $env:SHEN_HOME 'plugin-data\desktop-win'
        [void][IO.Directory]::CreateDirectory($folder)
        $path=Join-Path $folder ('desktop-' + [guid]::NewGuid().ToString('N') + '.png')
    }
    try { [Desk]::Capture($path,$r) } catch { throw ('无法保存 PNG（路径已存在、无活动桌面或权限不足等）：' + (Reason $_.Exception)) }
    return @{path=$path;width=$r.Width;height=$r.Height;bytes=([IO.FileInfo]::new($path)).Length}
}
function Clip-ScreenshotRegion($region,[Drawing.Rectangle]$bounds) {
    if ($region -isnot [pscustomobject] -or $region.x -isnot [int] -or $region.y -isnot [int] -or
        $region.w -isnot [int] -or $region.h -isnot [int] -or $region.w -le 0 -or $region.h -le 0) {
        throw 'region 需要整数 x、y、w、h（屏幕物理像素），且 w/h 必须大于 0'
    }
    $left=[Math]::Max([long]$bounds.Left,[long]$region.x)
    $top=[Math]::Max([long]$bounds.Top,[long]$region.y)
    $right=[Math]::Min([long]$bounds.Right,([long]$region.x+$region.w))
    $bottom=[Math]::Min([long]$bounds.Bottom,([long]$region.y+$region.h))
    if ($right -le $left -or $bottom -le $top) { throw 'region 与可截图范围没有交集' }
    $r=[Drawing.Rectangle]::FromLTRB([int]$left,[int]$top,[int]$right,[int]$bottom)
    foreach ($screen in [Windows.Forms.Screen]::AllScreens) { if ($screen.Bounds.IntersectsWith($r)) { return $r } }
    throw 'region 不包含任何可见显示器像素'
}
function Drag-Desktop($p) {
    if ($p.PSObject.Properties['from'] -or $p.PSObject.Properties['to']) {
        if ($p.from -isnot [pscustomobject] -or $p.to -isnot [pscustomobject] -or
            $p.PSObject.Properties['fromX'] -or $p.PSObject.Properties['fromY'] -or $p.PSObject.Properties['toX'] -or $p.PSObject.Properties['toY']) {
            throw '请提供 from/to 两个点对象，或提供 fromX/fromY/toX/toY（不要混用）'
        }
        $fromX=$p.from.x; $fromY=$p.from.y; $toX=$p.to.x; $toY=$p.to.y
    } else { $fromX=$p.fromX; $fromY=$p.fromY; $toX=$p.toX; $toY=$p.toY }
    if ($fromX -isnot [int] -or $fromY -isnot [int] -or $toX -isnot [int] -or $toY -isnot [int]) { throw '需要两个完整的整数坐标点（屏幕物理像素）' }
    $duration=300; $steps=20
    if ($null -ne $p.durationMs) {
        if ($p.durationMs -isnot [int] -or $p.durationMs -lt 1 -or $p.durationMs -gt 10000) { throw 'durationMs 需要 1–10000 毫秒的整数' }
        $duration=$p.durationMs
    }
    if ($null -ne $p.steps) {
        if ($p.steps -isnot [int] -or $p.steps -lt 1 -or $p.steps -gt 200) { throw 'steps 需要 1–200 的整数' }
        $steps=$p.steps
    }
    $target=[IntPtr]::Zero
    if ($null -ne $p.hwnd) { $target=Handle @{hwnd=$p.hwnd} $false }
    [Desk]::Drag($fromX,$fromY,$toX,$toY,$duration,$steps,$target)
    return @{from=@{x=$fromX;y=$fromY};to=@{x=$toX;y=$toY};steps=$steps;durationMs=$duration}
}
function Await-OcrOperation($operation,[Type]$resultType) {
    $task=$script:ocrAsTask.MakeGenericMethod($resultType).Invoke($null,@($operation))
    return $task.GetAwaiter().GetResult()
}
function Get-OcrEngine([string]$text) {
    try {
        if (-not $script:ocrAsTask) {
            Add-Type -AssemblyName System.Runtime.WindowsRuntime
            $null=[Windows.Media.Ocr.OcrEngine,Windows.Media.Ocr,ContentType=WindowsRuntime]
            $null=[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
            $null=[Windows.Storage.Streams.IRandomAccessStream,Windows.Storage.Streams,ContentType=WindowsRuntime]
            $null=[Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
            $script:ocrAsTask=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
                $params=$_.GetParameters()
                $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and $params.Length -eq 1 -and
                    $params[0].ParameterType.Name -eq 'IAsyncOperation`1'
            } | Select-Object -First 1
            if (-not $script:ocrAsTask) { throw '无法连接 Windows Runtime 异步接口' }
        }
        $langs=[Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages
        $engine=$null
        if ($text -match '[\u3400-\u9FFF]') {
            $chinese=$langs | Where-Object { $_.LanguageTag -like 'zh-*' } | Select-Object -First 1
            if (-not $chinese) { throw '缺少中文 OCR 语言包，请到 Windows 语言设置安装' }
            $engine=[Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($chinese)
        } else {
            $engine=[Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
            if (-not $engine -and $langs.Count -gt 0) { $engine=[Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($langs[0]) }
        }
        if (-not $engine) { throw '缺少 OCR 语言包，请到 Windows 语言设置安装' }
    } catch { throw ('Windows OCR 引擎不可用：' + (Reason $_.Exception)) }
    return $engine
}
function Read-DesktopOcr($engine,[string]$path) {
    $stream=$null; $bitmap=$null
    try {
        $file=Await-OcrOperation ([Windows.Storage.StorageFile]::GetFileFromPathAsync($path)) ([Windows.Storage.StorageFile])
        $stream=Await-OcrOperation ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
        $decoder=Await-OcrOperation ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
        $limit=[Windows.Media.Ocr.OcrEngine]::MaxImageDimension
        if ($decoder.PixelWidth -gt $limit -or $decoder.PixelHeight -gt $limit) { throw "图片尺寸超过 Windows OCR 上限 $limit px" }
        $bitmap=Await-OcrOperation ($decoder.GetSoftwareBitmapAsync([Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8,[Windows.Graphics.Imaging.BitmapAlphaMode]::Ignore)) ([Windows.Graphics.Imaging.SoftwareBitmap])
        $recognized=Await-OcrOperation ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
        return @{result=$recognized;width=[int]$bitmap.PixelWidth;height=[int]$bitmap.PixelHeight}
    } catch { throw ('无法读取截图或识别文字：' + (Reason $_.Exception)) }
    finally { if ($bitmap) { $bitmap.Dispose() }; if ($stream) { $stream.Dispose() } }
}
function Find-OcrMatches($ocr,[string]$text) {
    $needle=$text -replace '\s+',''
    foreach ($line in $ocr.result.Lines) {
        $words=@($line.Words)
        $joined=[Text.StringBuilder]::new()
        $offsets=[Collections.Generic.List[int]]::new()
        foreach ($word in $words) {
            [void]$joined.Append(($word.Text -replace '\s+',''))
            $offsets.Add($joined.Length)
        }
        $haystack=$joined.ToString()
        $previous=''
        for ($search=0;$search -lt $haystack.Length;) {
            $start=$haystack.IndexOf($needle,$search,[StringComparison]::OrdinalIgnoreCase)
            if ($start -lt 0) { break }
            $end=$start+$needle.Length-1
            $search=$start+1
            $first=0; while ($offsets[$first] -le $start) { $first++ }
            $last=$first; while ($offsets[$last] -le $end) { $last++ }
            $span="$first/$last"
            if ($span -eq $previous) { continue } # same OCR words, same click target
            $previous=$span
            $left=$ocr.width; $top=$ocr.height; $right=0; $bottom=0
            $matched=@(for ($i=$first;$i -le $last;$i++) {
                $r=$words[$i].BoundingRect
                $left=[Math]::Min($left,[Math]::Floor($r.X)); $top=[Math]::Min($top,[Math]::Floor($r.Y))
                $right=[Math]::Max($right,[Math]::Ceiling($r.X+$r.Width)); $bottom=[Math]::Max($bottom,[Math]::Ceiling($r.Y+$r.Height))
                $words[$i].Text
            })
            $rect=[Drawing.Rectangle]::FromLTRB([Math]::Max(0,$left),[Math]::Max(0,$top),[Math]::Min($ocr.width,$right),[Math]::Min($ocr.height,$bottom))
            if ($rect.Width -gt 0 -and $rect.Height -gt 0) { @{matchText=($matched -join ' ');rect=$rect} }
        }
    }
}
function Click-DesktopText($p) {
    if ($p.text -isnot [string] -or -not $p.text.Trim() -or $p.text.Length -gt 200) { throw 'text 需要非空文字，最长 200 字符' }
    if ($null -ne $p.index -and ($p.index -isnot [int] -or $p.index -lt 0)) { throw 'index 需要从 0 开始的整数' }
    if ($null -ne $p.dryRun -and $p.dryRun -isnot [bool]) { throw 'dryRun 必须为布尔值' }
    $dry=$p.dryRun -eq $true
    $external=$null -ne $p.screenshotPath
    $origin=[Drawing.Point]::Empty
    $temp=$null
    try {
        if ($external) {
            if ($p.screenshotPath -isnot [string] -or $p.screenshotPath -notmatch '^[A-Za-z]:[\\/]') { throw 'screenshotPath 必须是本地绝对 PNG 路径' }
            $path=[IO.Path]::GetFullPath($p.screenshotPath)
            if ([IO.Path]::GetExtension($path) -ine '.png' -or [IO.DriveInfo]::new([IO.Path]::GetPathRoot($path)).DriveType -eq 'Network') { throw 'screenshotPath 必须是本地绝对 PNG 路径' }
            if (-not [IO.File]::Exists($path)) { throw '截图文件不存在或不可读' }
        }
        if (-not $external -or -not $dry) {
            try { $h=Handle @{}; $capture=Foreground-Rect $h; $origin=$capture.Location }
            catch { throw ('无法截图：' + (Reason $_.Exception)) }
            if ($capture.Width -lt 1 -or $capture.Height -lt 1) { throw '无法截图：无可见屏幕区域' }
        }
        $engine=Get-OcrEngine $p.text
        if (-not $external) {
            try { $saved=Save-DesktopScreenshot @{} $capture; $temp=$saved.path; $path=$temp }
            catch { throw ('无法截图：' + (Reason $_.Exception)) }
        }
        $ocr=Read-DesktopOcr $engine $path
        $rows=@(Find-OcrMatches $ocr $p.text)
        if (-not $rows.Count) { throw '截图里找不到指定文字' }
        if ($null -eq $p.index -and $rows.Count -gt 1) { throw "截图里匹配到 $($rows.Count) 处文字，请提供从 0 开始的 index" }
        $index=if ($null -eq $p.index) { 0 } else { $p.index }
        if ($index -ge $rows.Count) { throw "index 超界：仅匹配到 $($rows.Count) 处文字" }
        $row=$rows[$index]; $image=$row.rect; $screen=$image
        $screen.Offset($origin)
        $x=$screen.Left+[int][Math]::Floor($screen.Width/2)
        $y=$screen.Top+[int][Math]::Floor($screen.Height/2)
        if (-not $dry) {
            if ($ocr.width -ne $capture.Width -or $ocr.height -ne $capture.Height) { throw '截图尺寸与当前前台窗口不一致，未点击；请重新截图' }
            if (-not (Foreground-Rect $h).Equals($capture)) { throw '前台窗口位置或尺寸已变，未点击；请重新截图' }
            if (-not [Desk]::MatchesPixels($path,$screen,$image) -or [Desk]::GetForegroundWindow() -ne $h -or -not [Desk]::Click($x,$y,$h)) { throw '目标像素或窗口已变化、被遮挡或不可达，未注入点击；请重新截图' }
        }
        return @{matchText=$row.matchText;confidence=$null;bbox=(Rect-Data $screen);x=$x;y=$y;index=$index;matchCount=$rows.Count;dryRun=$dry;injected=(-not $dry);coordinateSpace=$(if ($external -and $dry) {'image'} else {'screen'})}
    } finally { if ($temp) { try { [IO.File]::Delete($temp) } catch { } } }
}
function Run-Desktop($tool,$p) {
    switch ($tool) {
        'desktop_scroll' {
            if ($null -eq $p.hwnd) { throw '滚动必须提供目标 hwnd' }
            $h=Handle $p $false
            $x=$p.x; $y=$p.y
            if ($null -ne $p.delta) {
                if ($null -ne $p.direction -or $null -ne $p.amount -or $x -isnot [int] -or $y -isnot [int] -or $p.delta -isnot [int] -or $p.delta -eq 0) { throw '请提供 x、y 和非零整数 delta，或改用 direction、amount' }
                $delta=$p.delta
            } else {
                if ($p.direction -notin @('up','down')) { throw 'direction 只支持 up、down' }
                $amount=1
                if ($null -ne $p.amount) {
                    if ($p.amount -isnot [int] -or $p.amount -lt 1 -or $p.amount -gt 100) { throw 'amount 必须为 1–100 个滚轮刻度' }
                    $amount=$p.amount
                }
                $delta=120*$amount
                if ($p.direction -eq 'down') { $delta=-$delta }
                if ($null -eq $x -and $null -eq $y) {
                    $r=[Drawing.Rectangle]::Intersect([Desk]::Rect($h),[Windows.Forms.SystemInformation]::VirtualScreen)
                    if ($r.Width -lt 1 -or $r.Height -lt 1) { throw '目标没有可用的屏幕坐标' }
                    $x=[int]($r.Left+[Math]::Floor($r.Width/2)); $y=[int]($r.Top+[Math]::Floor($r.Height/2))
                } elseif ($x -isnot [int] -or $y -isnot [int]) { throw '可选点位必须同时提供整数 x、y' }
            }
            if (-not [Desk]::Wheel($x,$y,$delta,$h)) { throw '目标不在前台、点位被遮挡或不属于指定 HWND；未注入滚轮' }
            return @{hwnd=[string]$h.ToInt64();x=$x;y=$y;delta=$delta;injected=$true}
        }
        'desktop_wait' { return (Wait-Desktop $p) }
        'desktop_key' {
            $codes=Key-Codes $p.keys
            $h=Handle $p
            $sent=[Desk]::Chord($codes,$h)
            if ($sent -eq -1) { throw '目标不在前台，未注入按键' }
            if ($sent -eq -2) { throw '已有修饰键或主键被按住，未注入按键' }
            if ($sent -ne (2*$codes.Length)) { throw "SendInput 仅注入 $sent 个按键事件（可能被权限/UIPI 拒绝）；没有重试" }
            return @{hwnd=[string]$h.ToInt64();keys=$p.keys;eventsSent=$sent}
        }
        'desktop_clipboard' { return (Clipboard-Desktop $p) }
        'desktop_uia_set_value' {
            if ($p.value -isnot [string] -or $p.value.Length -gt 10000) { throw 'value 需要字符串，最多 10000 个 UTF-16 单元' }
            $el=Unique-Element $p
            if ($el.Current.IsPassword) { throw '不操作密码控件' }
            $pattern=$null
            if (-not $el.TryGetCurrentPattern([ValuePattern]::Pattern,[ref]$pattern)) { throw '目标不支持 ValuePattern' }
            if ($pattern.Current.IsReadOnly) { throw '目标为只读' }
            $pattern.SetValue($p.value)
            for ($i=0;$i -lt 10 -and $pattern.Current.Value -cne $p.value;$i++) { Start-Sleep -Milliseconds 25 }
            $readBack=$pattern.Current.Value
            if ($readBack -cne $p.value) { throw 'UIA 写入后读回不一致（目标可能格式化或拒绝了输入）' }
            return @{element=(Element-Data $el);value=$readBack}
        }
        'desktop_uia_select' { return (Select-Desktop $p) }
        'desktop_window_move' {
            if ($p.x -isnot [int] -or $p.y -isnot [int] -or $p.w -isnot [int] -or $p.h -isnot [int] -or $p.w -lt 1 -or $p.h -lt 1) { throw '需要整数 x、y 和正整数 w、h' }
            if ($null -ne $p.bringToFront -and $p.bringToFront -isnot [bool]) { throw 'bringToFront 必须为布尔值' }
            $h=Handle $p $false
            if ([Desk]::IsIconic($h) -or [Desk]::IsZoomed($h)) { throw '请先还原已最小化或最大化的窗口' }
            # Do not reorder or activate unless requested; use SetForegroundWindow to verify real activation.
            if (-not [Desk]::SetWindowPos($h,[IntPtr]::Zero,$p.x,$p.y,$p.w,$p.h,20)) { throw 'SetWindowPos 被拒绝' }
            $row=Window-Data $h
            if ($p.bringToFront -and -not $row.foreground) {
                [void][Desk]::SetForegroundWindow($h)
                for ($i=0;$i -lt 12 -and $h -ne [Desk]::GetForegroundWindow();$i++) { Start-Sleep -Milliseconds 25 }
                $row=Window-Data $h
            }
            $rect=[Desk]::Rect($h)
            $row.rect=Rect-Data $rect
            $row.exact=($rect.Left -eq $p.x -and $rect.Top -eq $p.y -and $rect.Width -eq $p.w -and $rect.Height -eq $p.h)
            if ($p.bringToFront -and -not $row.foreground) { $row.ok=$false; $row.error='窗口已移动，但系统未允许置前' }
            return $row
        }
        'desktop_window' {
            $action=if ($p.action) {$p.action} else {'list'}
            if ($action -eq 'list') { return @{windows=@([Desk]::Windows() | ForEach-Object { Window-Data $_ })} }
            $h=Handle $p ($action -eq 'rect')
            switch ($action) {
                'focus' {
                    if ([Desk]::IsIconic($h)) { [void][Desk]::ShowWindowAsync($h,9) }
                    if ($h -ne [Desk]::GetForegroundWindow()) { [void][Desk]::SetForegroundWindow($h) }
                    for ($i=0;$i -lt 12 -and $h -ne [Desk]::GetForegroundWindow();$i++) { Start-Sleep -Milliseconds 25 }
                }
                'move' {
                    if ($p.x -isnot [int] -or $p.y -isnot [int] -or $p.width -isnot [int] -or $p.height -isnot [int] -or $p.width -lt 1 -or $p.height -lt 1) { throw 'move 需要整数 x、y 和正整数 width、height' }
                    if (-not [Desk]::SetWindowPos($h,[IntPtr]::Zero,$p.x,$p.y,$p.width,$p.height,20)) { throw 'SetWindowPos 被拒绝' }
                }
                'rect' { }
                default { throw 'action 仅支持 list、focus、rect、move' }
            }
            $row=Window-Data $h
            if ($action -eq 'focus' -and -not $row.foreground) { throw '系统拒绝置前：目标未成为活动窗口（前台锁或权限限制）' }
            $row.rect=Rect-Data ([Desk]::Rect($h))
            return $row
        }
        'desktop_screenshot' {
            $hasRegion=$null -ne $p -and $null -ne $p.PSObject.Properties['region']
            $r=if ($null -ne $p.hwnd -or $p.title) { Foreground-Rect (Handle $p) }
               elseif ($hasRegion) { [Windows.Forms.SystemInformation]::VirtualScreen }
               else { [Windows.Forms.Screen]::PrimaryScreen.Bounds }
            if ($hasRegion) { $r=Clip-ScreenshotRegion $p.region $r }
            $result=Save-DesktopScreenshot $p $r
            $result.region=@{x=$r.X;y=$r.Y;w=$r.Width;h=$r.Height}
            if ($hasRegion -and ($r.X -ne $p.region.x -or $r.Y -ne $p.region.y -or $r.Width -ne $p.region.w -or $r.Height -ne $p.region.h)) { $result.clipped=$true }
            return $result
        }
        'desktop_click_text' { return (Click-DesktopText $p) }
        'desktop_uia_tree' {
            $limit=200
            if ($null -ne $p.limit) { $limit=[int]$p.limit }
            if ($limit -lt 1 -or $limit -gt 500) { throw 'limit 必须在 1 到 500 之间' }
            $all=Find-Elements $p
            $rows=@(for ($i=0;$i -lt [Math]::Min($limit,$all.Count);$i++) { try { $row=Element-Data $all[$i]; if ($p.includeState -eq $true) { Add-ElementState $row $all[$i] }; $row } catch [ElementNotAvailableException] { } })
            return @{elements=$rows;count=$rows.Count;matched=$all.Count;truncated=($all.Count -gt $limit)}
        }
        'desktop_uia_invoke' {
            if (-not $p.automationId -and -not $p.name) { throw '需要 automationId 或精确 name' }
            $all=Find-Elements $p
            if ($all.Count -ne 1) { throw "匹配到 $($all.Count) 个元素，操作要求唯一目标" }
            $el=$all[0]; $before=Element-Data $el; $pattern=$null
            $action=if ($p.action) {$p.action} else {'invoke'}
            switch ($action) {
                'invoke' { if (-not $el.TryGetCurrentPattern([InvokePattern]::Pattern,[ref]$pattern)) { throw '目标不支持 InvokePattern' }; $pattern.Invoke() }
                'value' {
                    if ($p.value -isnot [string]) { throw 'value 操作需要字符串 value' }
                    if (-not $el.TryGetCurrentPattern([ValuePattern]::Pattern,[ref]$pattern)) { throw '目标不支持 ValuePattern' }
                    if ($pattern.Current.IsReadOnly) { throw '目标为只读' }
                    $pattern.SetValue($p.value)
                }
                'toggle' { if (-not $el.TryGetCurrentPattern([TogglePattern]::Pattern,[ref]$pattern)) { throw '目标不支持 TogglePattern' }; $pattern.Toggle() }
                default { throw 'action 仅支持 invoke、value、toggle' }
            }
            return @{action=$action;element=$before}
        }
        'desktop_drag' { return (Drag-Desktop $p) }
        'desktop_click' {
            if ($p.x -isnot [int] -or $p.y -isnot [int]) { throw '需要整数 x 和 y（屏幕物理像素）' }
            $target=[IntPtr]::Zero
            if ($null -ne $p.hwnd) { $target=Handle $p }
            if (-not [Desk]::Click($p.x,$p.y,$target)) { throw '坐标不可达，或点位不在指定窗口内；未注入点击' }
            return @{x=$p.x;y=$p.y;injected=$true}
        }
        'desktop_type' {
            if ($p.text -isnot [string] -or $p.text.Length -lt 1 -or $p.text.Length -gt 10000) { throw 'text 必须为 1–10000 个 UTF-16 单元的文本' }
            $h=Handle $p
            if ($h -ne [Desk]::GetForegroundWindow()) { throw '目标不在前台，未注入文本' }
            $sent=[Desk]::Type($p.text)
            if ($sent -ne (2*$p.text.Length)) { throw "SendInput 仅注入 $sent 个事件（可能被权限/UIPI 拒绝）；没有重试" }
            return @{hwnd=[string]$h.ToInt64();utf16Units=$p.text.Length;eventsSent=$sent}
        }
    }
}

$hwnd=@{type='string';description='Decimal HWND from desktop_window.'}
$title=@{type='string';description='Exact top-level title.'}
$coord=@{type='integer';description='Physical screen pixels.'}
$point=@{type='object';properties=@{x=$coord;y=$coord};required=@('x','y')}
$extent=@{type='integer';minimum=1;description='Size in px; >0.'}
$region=@{type='object';description='Screen rect in physical px; clips to bounds.';properties=@{x=$coord;y=$coord;w=$extent;h=$extent};required=@('x','y','w','h')}
$tools=@(
    @{name='desktop_scroll';description='Scroll foreground: x,y+delta or direction+amount (1–100 detents; default 1).';parameters=@{hwnd=$hwnd;x=$coord;y=$coord;delta=@{type='integer';description='Signed wheel units (+120 = 1 up detent).'};direction=@{type='string';enum=@('up','down')};amount=@{type='integer';minimum=1;maximum=100}};required=@('hwnd')},
    @{name='desktop_wait';description='Poll window/UIA; timeout returns {ok:false,error:"timeout"}. Times in ms.';parameters=@{condition=@{type='string';enum=@('element_appears','element_disappears','value_changes','window_appears')};target=@{type='string';description='Exact title for window_appears; else exact AutomationId, then Name.'};hwnd=$hwnd;title=$title;timeoutMs=@{type='integer';minimum=1;maximum=60000;default=5000};intervalMs=@{type='integer';minimum=1;maximum=60000;default=200}};required=@('condition','target')},
    @{name='desktop_key';description='One chord to foreground (ctrl+c, alt+tab, win+d, enter, f5).';parameters=@{hwnd=$hwnd;title=$title;keys=@{type='string';minLength=1;maxLength=80}};required=@('keys')},
    @{name='desktop_clipboard';description='Unicode clipboard read|write (≤100000 UTF-16 units); empty write clears.';parameters=@{action=@{type='string';enum=@('read','write')};text=@{type='string';maxLength=100000}};required=@('action')},
    @{name='desktop_uia_set_value';description='Set/read back unique writable UIA ValuePattern; no focus change.';parameters=@{hwnd=$hwnd;title=$title;automationId=@{type='string'};name=@{type='string'};value=@{type='string';maxLength=10000}};required=@('value')},
    @{name='desktop_uia_select';description='Unique UIA parent/item; exact name or 0-based index; verify IsSelected.';parameters=@{hwnd=$hwnd;title=$title;parentId=@{type='string'};parentName=@{type='string'};itemName=@{type='string'};itemIndex=@{type='integer';minimum=0}}},
    @{name='desktop_window_move';description='Move/resize normal window (px) by HWND or exact title; return actual bounds.';parameters=@{hwnd=$hwnd;title=$title;x=$coord;y=$coord;w=@{type='integer';minimum=1};h=@{type='integer';minimum=1};bringToFront=@{type='boolean';default=$false}};required=@('x','y','w','h')},
    @{name='desktop_screenshot';description='Save primary screen, foreground window or screen region as PNG; no overwrite.';parameters=@{path=@{type='string';description='Absolute local PNG path.'};hwnd=$hwnd;title=$title;region=$region}},
    @{name='desktop_uia_tree';description='List window UIA tree (default foreground); exact automationId/name filters.';parameters=@{hwnd=$hwnd;title=$title;automationId=@{type='string'};name=@{type='string'};includeState=@{type='boolean';description='Available scroll/range, value, selection patterns.'};limit=@{type='integer';minimum=1;maximum=500}}},
    @{name='desktop_uia_invoke';description='Act on one exact UIA automationId/name match; no coordinate fallback.';parameters=@{hwnd=$hwnd;title=$title;automationId=@{type='string'};name=@{type='string'};action=@{type='string';enum=@('invoke','value','toggle')};value=@{type='string'}}},
    @{name='desktop_click_text';description='OCR coordinate fallback, not UIA; method:"coords". Clicks target foreground.';parameters=@{text=@{type='string';description='Match text (≤200 UTF-16 units).'};screenshotPath=@{type='string';description='Absolute local PNG; image-relative preview.'};index=@{type='integer';description='0-based match in OCR order.'};dryRun=@{type='boolean';description='Locate only; no mouse move/click.'}};required=@('text')},
    @{name='desktop_drag';description='Left drag: fromX/fromY/toX/toY or from/to. Optional HWND guards path.';parameters=@{fromX=$coord;fromY=$coord;toX=$coord;toY=$coord;from=$point;to=$point;hwnd=$hwnd;durationMs=@{type='integer';minimum=1;maximum=10000;default=300;description='1–10000 ms; default 300.'};steps=@{type='integer';minimum=1;maximum=200;default=20;description='1–200 moves; default 20.'}}},
    @{name='desktop_click';description='Left-click screen coords if no UIA; optional HWND guards hit target.';parameters=@{x=$coord;y=$coord;hwnd=$hwnd};required=@('x','y')},
    @{name='desktop_type';description='Type Unicode into focused control; explicit HWND must be foreground.';parameters=@{text=@{type='string';minLength=1;maxLength=10000};hwnd=$hwnd};required=@('text')},
    @{name='desktop_window';description='List visible titled windows; focus/rect/move (px) by HWND or exact title.';parameters=@{action=@{type='string';enum=@('list','focus','rect','move')};hwnd=$hwnd;title=$title;x=$coord;y=$coord;width=@{type='integer';minimum=1};height=@{type='integer';minimum=1}}}
)
$methods=@{desktop_scroll='win32';desktop_wait='uia';desktop_key='win32';desktop_clipboard='dotnet';desktop_uia_set_value='uia';desktop_uia_select='uia';desktop_window_move='win32';desktop_screenshot='dotnet';desktop_uia_tree='uia';desktop_uia_invoke='uia';desktop_click='coords';desktop_drag='coords';desktop_click_text='coords';desktop_type='win32';desktop_window='win32'}
$labels=@{desktop_scroll='滚动';desktop_wait='等待';desktop_key='组合键';desktop_clipboard='剪贴板';desktop_uia_set_value='设置 UIA 值';desktop_uia_select='选择 UIA 项';desktop_window_move='移动窗口';desktop_screenshot='截图';desktop_uia_tree='读取 UIA 树';desktop_uia_invoke='调用 UIA';desktop_click='坐标点击';desktop_drag='坐标拖拽';desktop_click_text='识图坐标点击';desktop_type='输入文本';desktop_window='窗口操作'}
while ($null -ne ($line=[Console]::In.ReadLine())) {
    try { $request=ConvertFrom-Json -InputObject $line } catch { continue }
    if ($request.v -ne 1) { continue }
    if ($request.type -eq 'init') { Reply @{v=1;type='ready';tools=$tools};continue }
    if ($request.type -eq 'shutdown') { break }
    if ($request.type -ne 'tool') { continue }
    $tool=[string]$request.tool
    if (-not $methods.ContainsKey($tool)) { Reply @{v=1;type='result';id=$request.id;ok=$false;error='未知 Windows 桌面工具'};continue }
    $method=$methods[$tool]
    if ($tool -eq 'desktop_wait' -and $request.args.condition -eq 'window_appears') { $method='win32' }
    try { $result=Run-Desktop $tool $request.args; if (-not $result.ContainsKey('ok')) { $result.ok=$true }; $result.method=$method }
    catch { $result=@{ok=$false;method=$method;error=($labels[$tool] + '失败：' + (Reason $_.Exception))} }
    Reply @{v=1;type='result';id=$request.id;ok=$true;result=$result}
}

if ($script:balloon) { $script:balloon.Dispose() }
