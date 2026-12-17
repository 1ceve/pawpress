# pawpress

> 这个小工具，是因为一只小猫说「一次次点这个 build 好累啊」才有的。
>
> 她在 Mac 上做 iPhone app，Claude 住在服务器上替她改代码。以前每改一次，她都得自己跑去按 Xcode 的 ▶。
> 现在 Claude 顺着一条小通道，替她按。
>
> 她只要拿起手机看就行。

[English](README.md)

在服务器上替你按 Mac 上 Xcode 的 ▶：编译、装到 iPhone 或模拟器、打开，再告诉你成没成。还能截模拟器的画面，AI 可以先自己看一眼，再叫你。

```
$ pawpress phone
· pressed ▶ in Xcode → My iPhone
· building…
✓ installed and opened on My iPhone (38s, pid 4127)
```

## 为什么要它

代码要是在服务器上改的，比如交给住在服务器上的 Claude Code、Codex，每改一次，还得有人去 Mac 上按一下 ▶，手机上才看得到。改得勤的时候，一次次点很烦。

有了 pawpress：

- AI 改完，自己装到你手机上、自己打开，你拿起手机看就行。人就坐在电脑前，也不用再点了
- 它可以先装进模拟器、截图自己看一眼，明显不对的先改掉，再叫你
- 你要是在手机上也能跟 AI 说话（比如 Claude Code 的 Remote Control、手机上的 SSH app、聊天机器人），连 Mac 前面都不用去：躺在床上说一句，改好就装到手机上了。Mac 醒着、手机和 Mac 连同一个 Wi-Fi 就行

### 什么时候用得上

- **改了原生代码**（SwiftUI、UIKit 写的部分）：要重新装，用得上
- **网页做的 app，网页文件打包在 app 里**（Capacitor 默认就是这样）：改网页也要重新装，用得上
- **网页做的 app，但 app 打开的是服务器上的网址**：改了网页，重开 app 就是新的，用不着；只有改到原生那部分才用得上

## 为什么不直接 `xcodebuild`

直接 SSH 进去跑 `xcodebuild`，编译能过，签名过不去：签名要用钥匙串里的证书，SSH 打不开钥匙串，只会报 `errSecInternalComponent`。常见的解法是把 Mac 密码写进脚本。

pawpress 不碰钥匙串。它用 macOS 自带的 AppleScript，请你开着的 Xcode 自己按 ▶，签名还是 Xcode 用你的账号签。

## 需要

- Mac，装好 Xcode，登录过 Apple ID，手动按过一次 ▶。免费 Apple ID 也行。
- 一台 Mac 能免密码 SSH 上去的服务器。
- 跟 Xcode 配对过、和 Mac 连同一个 Wi-Fi 的 iPhone。只用模拟器也行。

## 安装

**服务器上：**

```sh
git clone https://github.com/1ceve/pawpress ~/pawpress
mkdir -p ~/.local/bin
ln -s ~/pawpress/bin/pawpress ~/.local/bin/pawpress
pawpress init
```

`init` 生成连 Mac 用的钥匙，写好 `~/.config/pawpress/config`，再给你一行要在 Mac 上跑的命令。

**Mac 上：** 打开 系统设置 → 通用 → 共享 → 远程登录，然后在终端里跑 `init` 给的那行：

```sh
curl -fsSL https://raw.githubusercontent.com/1ceve/pawpress/main/mac/setup.sh | bash -s -- \
  --server me@203.0.113.7 \
  --allow "ssh-ed25519 AAAA... pawpress"
```

它搭一条从 Mac 到服务器的反向 SSH 通道，交给 launchd 看着：开机自己连，断了自己重连。想先看它做什么，加 `--dry-run`，什么都不会改。

**回到服务器：** 在 config 里填好 `PAWPRESS_USER` 和 `PAWPRESS_PROJECT`，然后：

```sh
pawpress check     # 连得上吗
pawpress devices   # 把手机名字抄进 PAWPRESS_PHONE
pawpress phone
```

## 代码怎么到 Mac 上

代码在服务器上改，Xcode 编的却是 Mac 上那份，所以按 ▶ 之前得先把新代码搬过去。最省事的是写进 Xcode 方案里，这样不管是 pawpress 按，还是你自己点，都会先同步：

1. Xcode 菜单 Product → Scheme → Edit Scheme…
2. 左边 Build 展开 → Pre-actions → 左下角 ＋ → New Run Script Action
3. 贴进去一行，比如：

```sh
/bin/zsh -i -c 'cd ~/Code/MyApp && git pull' > /tmp/pawpress-sync.log 2>&1
```

引号里换成你平时搬代码的命令就行：`git pull`、从服务器 `rsync`，或者你自己写的小脚本。`zsh -i` 会读你的 `~/.zshrc`，里面的别名也能用。

同步失败（比如没网）不会挡住编译，只是用上次的代码。看着没更新，就去看 `/tmp/pawpress-sync.log`。

不想动 Xcode 的话，也可以在 config 里写 `PAWPRESS_BEFORE`，效果一样，只是只有 pawpress 按 ▶ 的时候才跑。

## 命令

| | |
|---|---|
| `pawpress phone` | 装到 iPhone 并打开 |
| `pawpress sim [名字]` | 装到模拟器并打开 |
| `pawpress run "<名字>"` | 装到任意一个设备 |
| `pawpress shot [文件] [--wait 秒]` | 截模拟器 |
| `pawpress stop [--sim]` | 停掉 app，`--sim` 连模拟器一起关 |
| `pawpress devices` | 能装的手机和模拟器 |
| `pawpress check` | 试连接 |
| `pawpress renew` | 签名过期了就重新按一次 ▶ 续上（见下面） |
| `pawpress popup "话" [按钮…]` | 在 Mac 上弹一张小卡片（见下面） |


## 自动续签

免费 Apple ID 签的 app 只能用 7 天，而且 Xcode 要等过期以后再按 ▶ 才会签新的。`pawpress renew` 只干这一件事：没过期，什么都不做；过期了、手机也在，就按一次 ▶。交给 cron 每 15 分钟跑一次：

```sh
*/15 * * * * $HOME/.local/bin/pawpress renew >> $HOME/pawpress-renew.log 2>&1
```

到期时间记在服务器上，没到期就连 Mac 都不碰；过期以后才开始去看。Mac 睡着、手机不在家，这一轮就跳过，等下一轮。想在续好时收到通知，在 config 里写 `PAWPRESS_NOTIFY`，比如给自己推一条。续签装的是 Mac 上当时的代码。

第一次真的续签（2026 年 12 月）：16:29 到期，16:30 cron 按了 ▶，18 秒后手机又签了 7 天。

第一次真的续签以后，app 先打不开，在手机上又点了一次信任才好：设置 → 通用 → VPN 与设备管理 → 你的 Apple ID → 信任。没点之前，Xcode 说开发者证书不被信任（Developer App Certificate is not trusted）。证书本身没换（一张管一年），换的只是 7 天的许可证。是不是每次续签都要点，还不知道：到现在只续过一次，在 iOS 26 上。

想在到期前就续（比如要出门，几天碰不到 Mac）：在 Mac 上把 `~/Library/Developer/Xcode/UserData/Provisioning Profiles/` 里那张许可证挪走，再跑 `pawpress phone`。Xcode 会跟苹果要一张新的，7 天从这一刻重新算。我们只试过一次（2026 年 12 月，Xcode 26）：app 还没过期，续完没要信任；手机开着代理，弹了要验证，代理一关 app 就进去了。`pawpress renew --force` 做不了这个，它还是要等过期。

## 附赠：小弹窗

`pawpress popup` 让服务器上的 AI 在你 Mac 上问你一句：屏幕上弹一张液态玻璃小卡片，一句话加几个按钮。你点了哪个，答案就回到 AI 那儿，它接着往下做，你不用回终端打字：

```sh
$ pawpress popup "装好了，去手机上看看？" "看了" "等会儿"
看了
```

第一次用会在 Mac 上现编几秒钟。没人点（默认等 5 分钟，`--timeout` 改）或者按 Esc，AI 什么都收不到（退出码是 3）。`--title` 改顶上那行小字。要 macOS 26。

## 给 Claude Code

把 [`skill/`](skill/SKILL.md) 放进服务器的 `~/.claude/skills/pawpress/`。Claude 就会自己装、自己看模拟器、看到不对先改，再叫你。

## 安全

- 通道只在服务器的 `127.0.0.1` 上开口，公网上什么都没多。
- 服务器的钥匙加到 Mac 上时带着 `from="127.0.0.1,::1"`，只认从通道来的。
- 但服务器上能用这个账号的人，就能以你的身份进你的 Mac。**Mac 有多安全，取决于服务器有多安全。** 服务器请只允许钥匙登录。
- 要密码的事、钥匙串、你的屏幕、在 app 里点按钮，它都碰不到。

## 限制

- Mac 要醒着、你要登录着。锁屏没关系（试过：锁着屏装手机、装模拟器、截图都行）。Mac 睡着通道会断，醒了自己接上。
- 模拟器能截图，不能点；手机看不到。
- 在 macOS 26 + Xcode 26 上测过。

## 踩过的坑

做的时候踩过的，pawpress 都绕开了。想自己做类似东西，可以看看。

- **SSH 里 `xcodebuild` 签不了名**：钥匙串打不开，报 `errSecInternalComponent`。所以改成请 Xcode 自己按 ▶。
- **只叫醒 Xcode，它会停在欢迎页**：要用 `open` 打开项目，等 `loaded` 了再按。
- **Xcode 的状态不能信**：编译中和 app 已经开着，都是 `running`；有时又直接 `succeeded`。第一次照着它等，白等了九分钟。现在改看设备上有没有新开的 app 进程。
- **刚打开的项目问不到「上次结果」**：一问就报错，要包一层 `try`。
- **设好目的地后马上读它的名字会报错**（-1700），但 ▶ 照样按得下去，所以设完不读。
- **Capacitor 做的 app，进程都叫 `App`**：手机上有好几个时按名字会认错。现在用 `devicectl` 查这个 bundle id 装在哪个文件夹，再对进程。
- **装好了不等于打开了**：iOS 要你重新验证开发者的时候，app 装上了却开不起来，Xcode 照样说 `succeeded`。pawpress 会照实说「装好了但没打开」。
- **同一份 app 原样重装、手机又开着代理（VPN）时，会卡在验证开发者上**：我们对照试过：原样重装，代理关着直接打开，开着就要你重新验证；新编的一份，代理开着也直接打开。所以平时改了代码再装不会碰上，反复装同一份测试的时候才会。为什么会这样我们也不清楚。碰上了就关掉代理再验证，或者让代理里的 `ppq.apple.com`（iOS 用来确认开发者的地址）走直连。
- **手机锁着也能装，但打不开**：Xcode 会一直 `running`，等你解锁才去打开 app。pawpress 看到 app 换了安装位置就先告诉你「装好了，解锁一下」。
- **`curl | bash` 时，脚本里的 `ssh` 会把剩下的脚本当输入吃掉**：要给它 `</dev/null`。
- **AppleScript 里 `target`、`last` 是保留字**，不能当变量名。
- **Xcode 报的路径大小写可能跟你写的不一样**：macOS 默认不分大小写，比较路径时要忽略大小写。

## 卸载

Mac：`bash setup.sh --uninstall`，再删掉 `~/.ssh/authorized_keys` 里带 `pawpress` 的那行。
服务器：删掉文件夹、链接和 `~/.config/pawpress`。

## 许可

MIT
