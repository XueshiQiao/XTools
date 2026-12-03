# 调查记录：2026-12-03 一按键盘整机卡几秒

## 现象

- 只要按一下键盘，整个系统马上卡几秒：字打不出来，拖窗口也拖不动；鼠标指针还能动。
- 过一会儿自己恢复，再按一下键盘又卡一次。
- 时间：2026-12-03 上午 10:46 到 10:56。

## 背景知识：「拦截键盘的程序」是什么

macOS 允许程序在系统的按键通道上挂一个钩子（CGEventTap）。挂了「可拦截」钩子的程序，每个按键都要先交给它处理，它返回以后按键才继续往下走：

```
你按下一个键
    → 按顺序交给每个挂了「可拦截」钩子的程序（XTools、Flowy、屏幕共享的 RFBEventHelperd、WeType 输入法……）
    → 全部放行之后，才送到你正在打字的窗口
如果 其中一个程序迟迟不返回：
    后面所有程序和窗口都在排队 → 字打不出来，窗口也跟着卡
鼠标指针移动：
    由系统直接画，不经过这些按键钩子 → 所以指针还能动
```

## 查过什么、结果如何

当时用 `CGGetEventTapList` 每半秒读一次每个钩子的按键延迟。

| 时间 | 做了什么 | 结果 |
|---|---|---|
| 10:47 前后 | 退出 HyperCapslock | 它不在钩子列表里了，不是它 |
| 10:47 前后 | 关掉 Flowy（当时记录延迟约 70 秒） | 还是卡 |
| 10:49 前后 | 关掉 WeType；关掉系统设置里的「屏幕共享」「远程管理」 | 还是卡 |
| 10:50–10:51 | 观察剩下的三个钩子：XTools-Debug、RFBEventHelperd、WeType | RFBEventHelperd 和 WeType 的延迟几乎完全一样（1747.1 毫秒对 1747.2 毫秒），说明按键在到达它们之前就已经被堵住了，它们只是在排队。排在它们前面的只有 XTools-Debug（XTools 的钩子用 `headInsertEventTap` 插在最前面） |
| 10:51:30 前后 | 关掉 Orca 残留的 3 个后台进程 | Orca 的进程不在钩子列表里 |
| 10:51:57 | 关掉 XTools-Debug（从 Xcode 跑起来的调试版，11-29 19:04 启动，已经跑了 4 天），以及它下面一个跑了 3 天多的 `git diff` 子进程 | 十几秒内消化完堵住的按键，10:52:12 以后每个按键 3 到 30 毫秒，用户确认恢复 |
| 10:54 | 重新打开 Flowy | 用户感觉正常 |
| 10:55 | 监视脚本又报了 9 到 12 秒的延迟（这时 XTools-Debug 是关着的） | 用户当时说已经不卡了。这几个数字可疑，见下面「还没解释的地方」 |

## 目前的结论

**最可能的原因是 XTools-Debug 的按键钩子（Naga 工具里的 `KeySwallower`）卡住了，但没有百分之百证实。**

XTools 为什么要拦截按键：

```
Razer Naga 鼠标的侧键，发出来的是键盘按键 F13–F18
macOS 不允许程序独占键盘类的 HID 设备（IOHIDManagerOpen 返回 kIOReturnNotPrivileged）
所以 KeySwallower 在按键通道最前面挂了一个「可拦截」钩子：
    每个 keyDown / keyUp（所有按键，不只是 F13–F18）都先交给它
    如果 是 F13–F18：吞掉，不让它到达任何 app
    如果 正在录制快捷键：吞掉第一下按键，记录成快捷键
    否则：放行
```

问题出在钩子的回调跑在**主线程**上（`CFRunLoopAddSource(CFRunLoopGetMain(), ...)`）：

```
如果 XTools 的主线程正忙（界面刷新、某个同步操作、调试版本身更慢……）：
    系统里每一个按键都要等 XTools 主线程空下来才能放行
    等到超时，系统把钩子停用，并发一个 tapDisabledByTimeout
    KeySwallower 收到 tapDisabledByTimeout 后立刻重新启用钩子
    → 下一个按键又要等主线程 → 又卡一次
```

这和「每按一次键就卡几秒，过一会儿恢复，再按又卡」的现象吻合。

## 还没解释的地方（剩下的怀疑）

- XTools-Debug 自己那一行的延迟一直显示 0.0 毫秒。按理说堵住的那个钩子自己也该有延迟，可能是这个统计在回调没返回之前不更新，没法确认。
- 统计里平均值和最大值总是相等，看起来记的是「最近一个按键」而不是平均值；而且延迟是用按键的时间戳算的，程序自己合成出来的按键如果带着旧时间戳，也会显示很大的延迟。所以 10:55 那次 9 到 12 秒的读数可能不是真的卡（用户当时说不卡）。
- XTools-Debug 跑了 4 天都没事，为什么今天上午开始卡，不知道。当时没有对它采样，主线程在忙什么已经查不到了。
- `git diff` 子进程的父进程是 XTools-Debug，但当前 main 分支的代码里找不到会启动 `git diff` 的地方。那个调试版的 DerivedData 已经不在了，无法确认它是从哪份代码编出来的。
- `~/Library/Logs/XTools/XTools.log` 不存在，所以也没有钩子超时的日志可以对照。

## 下次再卡时先做什么

1. 读一遍钩子列表和延迟，看谁在排队、谁在最前面。
2. 对排在最前面的那个程序采样主线程：`sample <pid> 3`，看主线程卡在哪个函数。这一步这次没做，是最大的缺口。
3. 再决定关哪个程序。

## 最初想的改法（被下面的实际改法取代）

~~1. 把钩子挪到单独的线程。2. 只在接着 Naga 时才挂钩子。3. 超时写日志并加保护。~~

这三条都是在「软件拦截按键」的框架里修补。用户指出侧键本来就和 F13–F18 没关系，不该走这条路，应该照 XTools-Win 的做法从硬件层改。

## 实际改法（2026-12-03 下午）

照 XTools-Win（`src-tauri/src/tools/razer_naga/`）移植：把侧键映射直接写进鼠标板载内存。

```
旧做法（已删除）：
    侧键 → 鼠标发出 F13–F18 → XTools 主线程上的常驻按键钩子吞掉 → 再模拟出目标快捷键
    → 系统里每个按键都要经过 XTools 主线程
新做法：
    在 XTools 里给侧键设快捷键：
        用 Razer 的 HID 协议（90 字节 Feature Report，命令 class 0x02 / id 0x0C）写进鼠标当前的板载配置
        并同时写一份到 profile 0（实时生效的那一份），再读回来确认
    之后按侧键：鼠标自己发出目标快捷键，XTools 不在按键路径上
    只有点「录制快捷键」那几秒：临时挂一个钩子，跑在单独线程上，录到一个键、按 Esc、或 5 秒超时就拆掉
    所有 HID 读写都在后台串行队列上，主线程不做任何阻塞的事
```

- 删掉的文件：`KeySwallower`、`SeizeBackend`、`InputBackend`、`ShortcutEmitter`、`NagaDevice`、`ButtonMapping`、`CapturedKey`、`Shortcut`、`NagaMappingStore`。旧的 UserDefaults 键 `naga.mapping.v1` 在启动时清掉。
- 新增：`Model/NagaProtocol.swift`（协议的纯计算部分，有单元测试）、`Service/NagaHIDDevice.swift`（IOKit 收发）、`Service/ShortcutCaptureTap.swift`（只在录制时存在的钩子）、`Model/NagaActionText.swift`。
- 和 Windows 版的一个差别：Windows 的 Feature Report 缓冲区开头多一个 report id 字节（91 字节），macOS 上 report id 单独传，线上就是 90 字节，所以所有偏移量都比 Windows 代码少 1。

### 验证情况

- 编译通过，15 个单元测试全部通过（9 个是新的协议测试，照搬了 Windows 版的测试用例）。
- **还没有在真鼠标上试过**：改代码时鼠标没接在这台 Mac 上。下面几点要接上鼠标才知道：
  - 支持列表里只有 Naga V3 Pro（PID 0x00E7 有线、0x00E8 2.4G 接收器），照抄 Windows 版。旧的 Mac 代码注释写的是「Naga V2 Pro」，如果鼠标其实是 V2 Pro，界面会显示「找到了 Razer 设备但不在支持列表里」，并显示它的 PID。
  - macOS 上用 `IOHIDDeviceSetReport` / `IOHIDDeviceGetReport` 发 Feature Report 到鼠标的控制接口能不能通（Windows 上是通的）。打不开时界面会提示去「输入监控」里允许 XTools。
  - 写进去以后按侧键，看界面底部「按键测试」显示的是不是刚设的快捷键。
