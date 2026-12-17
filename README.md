# Codex Pencil

[English](README.en.md) · [下载 Skill](https://github.com/xuboxia/codex-pencil/releases/latest/download/codex-pencil.zip) · [查看源码](skills/codex-pencil/assets/Sources)

我复习概率论的时候，想把手写过程发给刚才出题的 Codex，又懒得每道题都截图。于是我给草稿纸加了个发送键。

现在可以发给 Codex，也可以发给这台 Mac 上的 Claude Code。写完点一下发送，有笔迹的几页会一起交给你选的对话。双击 Apple Pencil 切到橡皮，擦完一抬笔，下一笔可以直接写。每条对话有自己的草稿。

## 怎么装

这是一个**在 Mac 上运行的手写板**，通过[随航](https://support.apple.com/zh-cn/102597)把窗口放到 iPad。Skill 负责在本机编译并打开这个小工具。

准备一台装有 macOS 14 或更新版本的 Mac、支持随航的 iPad、与之兼容的 Apple Pencil，以及已登录的 Codex 桌面版或本机 Claude Code。首次编译需要带 Swift 的 Apple 命令行工具，缺少时在终端运行 `xcode-select --install`。无需另填 API Key。

## 在 Claude Code 里接收手稿

1. [下载 ZIP](https://github.com/xuboxia/codex-pencil/releases/latest/download/codex-pencil.zip)，解压后把 `codex-pencil` 文件夹放进 `~/.claude/skills/`。打开文件夹就应该能看到 `SKILL.md`。升级前先保存并退出旧版，用新版目录里的 `bash scripts/board.sh install` 重新编译。
2. 在本机 Claude Code 要讲题的对话里输入 `/codex-pencil`。第一次运行需要同意在 Mac 上编译、打开手写板和接收文件。对话会告诉你会话编号的末 8 位。
3. 手写板选择「Claude Code」，核对末 8 位后点「使用这条对话」。如果手写板已经开着，先点「切换对话」。用随航把手写板移到 iPad，写完后点「发送」。
4. 每次等一份手稿，最多等 8 分钟。「已接收」表示本机接收器拿到了图片。允许 Claude Code 读取图片后，讲评会出现在原对话中。要交下一份、等超时了或中途退出了，再运行一次 `/codex-pencil`。草稿仍在。

<img src="docs/chat-picker.png" alt="在手写板选择 Claude Code，用会话编号末 8 位区分两个模拟接收端。" width="525">

只有主动等待的对话才会出现。这里使用的是 [Claude Code 本机 Skill](https://code.claude.com/docs/en/skills) 和文件读取权限。Claude 网页版不能直接运行这块 Mac 手写板。这个功能不需要安装 Codex，也不需要把 Claude 的密钥交给手写板。

## 在 Codex 里接收手稿

在 Mac 上的 Codex 里输入下面这段话。

```text
请用 $skill-installer 从 https://github.com/xuboxia/codex-pencil/tree/main/skills/codex-pencil 安装 codex-pencil，再按 SKILL.md 在本机编译并打开手写板。让我自己选目标对话，不要试发消息。
```

如果 Codex 提示需要重启才能发现新 Skill，重启后输入 `$codex-pencil 打开手写板`。也可以下载上面的 Skill 压缩包，解压后把整个 `codex-pencil` 文件夹放到 `~/.codex/skills/`，检查里面直接有 `SKILL.md`。

### 如何选 Codex 对话

1. 在这台 Mac 的 Codex 里打开一条本机对话，先发一道题。刚建的空对话可能还不在列表里。
2. 手写板会列出最近的对话。搜标题，选中目标，点「使用这条对话」。同名时核对日期和编号尾数，也可以粘贴本机 `codex://threads/…` 链接或完整对话 ID 搜索。
3. 点「打开对话」核对。下次打开会记住选择。换科目时点「切换对话」即可，切换本身不会发送任何东西。
4. 在 Mac 上把 iPad 设为扩展显示器，将手写板拖过去。用笔写完后，用笔尖点「发送」，或按 ⌘ 回车。到 Mac 上看回复。

手写板界面跟随系统语言，支持中文和英文。Codex 选项只列出当前账户可见、未归档的本机对话。普通网页版 ChatGPT 和远程主机暂不支持。

## 写题时

| 想做什么 | 操作 |
| --- | --- |
| 擦一笔 | 页面已有笔迹时，轻点两下支持此手势的笔身，擦完抬笔就恢复书写。随航设置里要开启「轻点两下」。 |
| 连续擦除 | 点工具栏的「橡皮」，擦完再点「笔」。不支持双击的笔也可以这样用。 |
| 继续往下写 | 双指上下滑动或点 ↓。**清空草稿**会清掉当前对话的全部手写页，需再次点击确认。 |
| 发送 | 所有有笔迹的页面一起发出，包括屏幕外的内容。修改后重发会发送当前整份草稿。 |
| 笔没反应 | 抬笔离开屏幕后再落笔，或按 Esc 恢复输入。为防误触，写字和发送请用笔，普通鼠标点击不能代替笔尖。 |

「已排队」表示 Codex 收到了提交请求。请保持目标对话打开。如果超时或没有回音，先去原对话核对，避免重复提交。

## 隐私与兼容性

- Claude Code 的接收器在用户目录下临时保存 PNG。读取完毕后，Skill 会按回执编号清理这次的图片副本。中途退出或读取被拒绝时，临时图片可能保留在 `~/Library/Application Support/Codex Pencil/Claude Code/`。清理副本不会清空手写板里的草稿。
- 两种连接各自保存草稿。选择对话时不会发送图片。按下发送后，你所选的助手会按它的服务设置处理手稿。测试使用本机模拟会话，验证多页图片、回执和中断情况，没有发送真实对话。

- 应用通过 Codex 桌面版内置的 [app-server](https://developers.openai.com/codex/app-server/) 搜索对话、核对目标，再提交手写 PNG 和一句请求讲评的文字。没有独立转发服务器。选择对话时只查列表，不上传笔迹。
- 选中的对话 ID 和按对话保存的笔迹存放在 `~/Library/Application Support/Codex Pencil/`。草稿保存在本机，不随安装包分发。共享电脑时请使用各自的 macOS 账号。
- 对话队列接口仍属实验功能，桌面版更新可能影响兼容性。开发验证环境为 Apple Silicon、macOS 27、Swift 6.3.2、桌面内置 CLI 0.177.4。验证覆盖编译、选择、草稿隔离、PNG 导出和隔离队列回执。Apple Pencil 与随航的实际手感取决于设备。
- 这是独立制作的工具。下载包包含源码和安装脚本，在本机编译并临时签名，不含作者的对话配置、预编译 App 或登录信息。

## 从仓库运行

```bash
git clone https://github.com/xuboxia/codex-pencil.git
cd codex-pencil
bash skills/codex-pencil/scripts/board.sh open
```

脚本在首次启动时构建 `~/Applications/Codex Pencil.app`。以后可以直接从访达打开。若更新过源码，退出应用后运行 `bash skills/codex-pencil/scripts/board.sh install` 重新构建。脚本不下载依赖。

- `bash skills/codex-pencil/scripts/board.sh check` 检查 Swift 源码和应用清单。
- `bash skills/codex-pencil/scripts/board.sh doctor` 检查本机对话列表和精确查找，不发送消息。没有构建时会先编译。
- `bash tests/run.sh` 使用模拟对话和临时目录测试，不接触真实对话。

卸载时先退出应用，移走 App 和 Skill 目录。如果也不想保留草稿，再备份或移走上面的本机数据目录。
