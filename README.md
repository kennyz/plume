<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-128@2x.png" width="104" alt="Plume">
</p>

# Plume

Plume 是一个 macOS 菜单栏英文输入助手。在任意应用中按快捷键呼出浮窗，用英文写下想法，遇到不会写的词可以直接填中文。按一次 **Tab** 查看英文建议和中文讲解，再按一次接受。

[下载 macOS 版本](https://github.com/kennyz/plume/releases/latest) · [从源码构建](#从源码构建) · [反馈问题](https://github.com/kennyz/plume/issues)

支持 macOS 14 及以上版本，兼容 Apple Silicon 和 Intel。使用 Swift、AppKit 和 SwiftUI 开发。

<p align="center">
  <img src="docs/screenshots/mixed-input.png" width="518" alt="Plume 中英混写示例，将 he don't know how to 申请 a refund 改为 He doesn't know how to apply for a refund.，并解释主谓一致和动词搭配。">
</p>

## 看懂每一次修改

输入 `I look forward to hear from you.`，按 **Tab** 查看建议。Plume 会标出 **hearing**，并用中文解释改动。你可以再按一次 **Tab** 接受，也可以保留原句。

<p align="center">
  <img src="docs/screenshots/english-correction.png" width="518" alt="Plume 英文校正浮窗，高亮 hearing，显示中文释义、语法讲解及忽略和接受按钮。">
</p>

打字和停顿不会触发请求。校正、翻译和讲解在同一次请求中完成，接受或撤销建议不会再次调用模型。实际输出取决于所选模型。

## 开始使用

1. 从 [Releases](https://github.com/kennyz/plume/releases/latest) 下载通用版 ZIP，解压后将 Plume.app 拖入“应用程序”，双击打开。公开的 0.3.2 下载包已使用 Developer ID Application 签名，通过 Apple 公证并附带公证票据。若你下载过早期未公证的 0.3.2，请重新下载。
2. 启动 Plume，填写 OpenAI Chat Completions 兼容接口的地址、模型 ID 和可选的 API Key。点击“测试连接”会发送一条固定英文例句。确认后保存。
3. 如需自动回填，在 Plume 设置中点“开启辅助功能…”，按 [Apple 的说明](https://support.apple.com/guide/mac-help/allow-accessibility-apps-to-access-your-mac-mh43185/mac) 授权。仅使用剪贴板时可跳过这一步。
4. 回到目标应用，把光标放在输入框内，按 **⌥ Space** 呼出。点击浮窗右上角齿轮可修改快捷键。也可以左键点击菜单栏羽毛图标切换浮窗，右键打开设置或退出。

## 快捷键

| 按键 | 操作 |
| --- | --- |
| ⌥ Space | 呼出或收起浮窗，可在设置中重新录入 |
| Tab | 第一次校正，第二次接受。失败后可手动重试 |
| ⌘ Z | 撤销已接受的建议 |
| Return | 复制当前输入框中的文字，在目标可用时插入 |
| ⇧ Return | 换行 |
| Esc | 收起浮窗，草稿暂存在内存中 |

浮窗优先选择已启用的英文键盘，可以随时切换到中文。呼出快捷键可使用 ⌘、⌥、⌃ 和其他按键的组合，可加 ⇧，也可使用 F1–F20。按 Esc 取消录入，点“恢复默认”再保存即可还原。

## 光标定位和回填

- 通过快捷键或菜单栏呼出时，浮窗优先靠近光标，下方空间不足时移到上方。无法获取光标坐标时，会尝试使用输入框位置或鼠标位置。
- 底栏显示“插入并复制”时，回车会先写入剪贴板，再核对原窗口、输入框和选区。已选中的文字会保留，新内容插在选区末尾。未接受的建议不会替换原文。
- 支持直接写入选区的输入框使用辅助功能接口。部分编辑器会收到一次粘贴命令，应用也可能拦截粘贴。焦点改变、无权限、遇到受保护字段或无法确认插入位置时，请检查目标框并按需手动粘贴。
- 启动应用和从设置页返回时没有绑定外部输入框。若更新后授权失效，请在辅助功能列表中核对应用路径和签名。

## 模型和隐私

- 可接入本地模型或远程服务。本地示例地址为 `http://127.0.0.1:1234/v1`。请填写实际加载的模型 ID。模型和推理服务需要自行提供。
- 支持基础地址或完整的 `/chat/completions` 地址。根地址自动补全 `/v1/chat/completions`。仅回环地址允许 HTTP，远程服务须使用 HTTPS。不跟随重定向，不支持查询参数或仅提供 Responses API 的服务。
- 接口需支持非流式 system 和 user 消息。模型需能按提示返回 JSON 文本。API Key 使用 Bearer 认证并保存在 macOS 钥匙串中。
- 只有手动校正或重试才会将浮窗草稿发给所选服务，每次最多 8,000 个字符。Plume 不保存输入历史，外部服务可能记录请求。退出应用会清除内存中的草稿，剪贴板中的文字由系统管理。

## 从源码构建

打开 `Plume.xcodeproj`，选择 Plume scheme 和 My Mac，在 Xcode 中运行。项目没有第三方运行时依赖。也可以使用命令行。

```sh
git clone https://github.com/kennyz/plume.git
cd plume
xcodebuild -project Plume.xcodeproj -scheme Plume -destination 'platform=macOS' test
xcodebuild -project Plume.xcodeproj -scheme Plume -configuration Release -derivedDataPath build build
open build/Build/Products/Release/Plume.app
```

快捷键测试会短暂注册 ⌃⌥E、⌃⌥P 和 ⌃⌥M。测试使用独立剪贴板，接口测试不会请求外部服务。若新增源文件，可用 XcodeGen 从 `project.yml` 重新生成工程。
