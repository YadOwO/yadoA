# 截图记账预设

预设包含两个动作：系统「截屏」，然后调用芽豆账本（工程名 yadoA）的 `ScreenshotBookkeepingIntent`。
第二步的 `screenshot` 参数已连接到第一步输出。用户在设置页点「立即添加」确认添加，再到系统设置绑定「轻点背面」。

第二步写死了 App 的 Bundle ID，所以线上包和 dev 包各有一份模板；快捷指令的名字就是用户在「轻点背面」列表里要找的名字，所以中文、英文也各有一份：

| 环境 | 语言 | Bundle ID | 签名文件 | iCloud 链接 |
| --- | --- | --- | --- | --- |
| 线上 | 中文 | `top.yado1225.yadoA` | `芽豆账本截图记账.shortcut` | https://www.icloud.com/shortcuts/371a7a6fae0e47b8b494db824d28bd0d |
| dev | 中文 | `top.yado1225.yadoA.dev` | `芽豆账本截图记账（dev）.shortcut` | https://www.icloud.com/shortcuts/a33c965ea06f4e6a8d0031b17d01b412 |
| 线上 | 英文 | `top.yado1225.yadoA` | `Yado Asset Screenshot Bookkeeping.shortcut` | https://www.icloud.com/shortcuts/3a7e41966d834a4592d82856baba9bd2 |
| dev | 英文 | `top.yado1225.yadoA.dev` | `Yado Asset Screenshot Bookkeeping (dev).shortcut` | https://www.icloud.com/shortcuts/0b2aa94371de47148f85c6ab7a2d0188 |

- 链接写在 `AuthConfig` 各环境的 `screenshotShortcutTemplateURL`（中文）和 `screenshotShortcutTemplateURLEnglish`（英文），设置页「立即添加」按 App 界面语言打开其中一个：简体、繁体中文用中文那份，其他语言用英文那份。
- 四个链接都在作者的快捷指令 App 里生成（2026-12-20，快捷指令经 iCloud 在手机和 Mac 间同步），对应作者快捷指令里同名的四个快捷指令。不要删掉它们或停止共享，否则链接失效。
- 链接是生成那一刻的快照：只改 App 里的记账逻辑（AI、提示词、Intent 内部）不用动链接；只有模板本身要变（动作、参数、名称、图标，或 Intent 的标识、Bundle ID 变了）才要按下面的步骤重新生成链接、更新这里和 `AuthConfig`。
- `ScreenshotBookkeeping.plist`：从线上 iCloud 模板下载的可读源文件。
- `ScreenshotBookkeeping-en.plist`：英文模板的源文件，和上面只差第二步缓存的动作名（`Record from Screenshot`）。dev 版把 `top.yado1225.yadoA` 换成 `top.yado1225.yadoA.dev` 再签名。
- 快捷指令的名字不在 plist 里：导入时取签名文件的文件名，所以签名输出的文件名就是用户看到的名字。
- 图标：`WFWorkflowIcon` 的 glyph 为 61440（显示所调用 App 的图标），颜色 4282601983（红）。没装芽豆账本的 Mac 上显示成默认图形。
- `.shortcut`：苹果签名文件，「任何人」导入模式。

## 修改模板

1. 改 plist，转成二进制：`plutil -convert binary1 X.plist -o X.wflow`（`shortcuts sign` 不认 XML plist）。
2. 签名：`shortcuts sign --mode anyone --input X.wflow --output 芽豆账本截图记账.shortcut`。
3. 打开签名文件导入快捷指令 App，在 iPhone 或 Mac 的快捷指令 App 里「共享 → 拷贝 iCloud 链接」。链接只能这样生成，脚本拿不到。
4. 把新链接填进 `AuthConfig` 和上表。

未安装芽豆账本的 Mac 会将第二步显示为未知动作；不要因此删除或替换该动作。
不要直接编辑签名后的 `.shortcut` 文件，也不要把入口改回空白的 `shortcuts://create-shortcut`。

苹果参考：[分享快捷指令](https://support.apple.com/guide/shortcuts-mac/share-shortcuts-apdf01f8c054/mac)、[使用命令行签名](https://support.apple.com/en-gb/guide/shortcuts-mac/apd455c82f02/mac)。
