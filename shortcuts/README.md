# 截图记账预设

预设包含两个动作：系统「截屏」，然后调用芽豆账本（工程名 yadoA）的 `ScreenshotBookkeepingIntent`。
第二步的 `screenshot` 参数已连接到第一步输出。用户在设置页点「立即添加」确认添加，再到系统设置绑定「轻点背面」。

第二步写死了 App 的 Bundle ID，所以线上包和 dev 包各有一份模板：

| 环境 | Bundle ID | 签名文件 | iCloud 链接 |
| --- | --- | --- | --- |
| 线上 | `top.yado1225.yadoA` | `芽豆账本截图记账.shortcut` | https://www.icloud.com/shortcuts/371a7a6fae0e47b8b494db824d28bd0d |
| dev | `top.yado1225.yadoA.dev` | `芽豆账本截图记账（dev）.shortcut` | 还没生成，dev 包暂用线上链接 |

- 链接写在 `AuthConfig` 各环境的 `screenshotShortcutTemplateURL`，设置页「立即添加」打开它。
- `ScreenshotBookkeeping.plist`：从线上 iCloud 模板下载的可读源文件。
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
