# 星芽 · Xingya

一位住在 macOS 桌面上的中英双语剑士。用一句话让她拔剑挥砍、向你招手，或者自己编一段双手舞。她能记住你给动作的评价，在下一次挑选动作时用到它。

<p align="center">
  <img src="./星芽-面部近景.png" width="39%" alt="星芽正面实机近景">
  <img src="./星芽-侧颜.png" width="39%" alt="星芽侧面实机近景">
</p>

**版本 4.4.1**　修正了下颌轮廓与颈部衔接。图中为同一骨架在 SceneKit 中的实时模型。

[下载应用和完整源码](https://github.com/William7743/Xingya/releases/tag/v4.4.1) · [使用说明](使用说明.md) · [神经元和训练实验](星芽-神经元与新训练.md) · [性能及资料来源](星芽-神经与性能.md)

## 先玩起来

下载 Release 中的 **Xingya-4.4.1-macOS-x86_64.zip**，解压并打开「星芽」。点击角色打开聊天，右键角色切换全身、半身或查看神经网络。可以先试试这些话。

| 想体验的内容 | 中文 | English |
| --- | --- | --- |
| 连贯动作 | 拔剑挥砍 | Draw your sword and slash |
| 自主编舞 | 自己编一段舞 | Make up a dance |
| 手势互动 | 猜拳 | Rock paper scissors |
| 观察神经信号 | 看看神经元 | Show me a neuron |

在 Intel Mac 上构建测试，含 x86_64 本地推理组件。分发包为本机临时签名，未做 Apple 公证。语音进程使用 Python 3.11，具体路径和本机依赖见 [复建说明](BUILD.md)。在线模式需要本机安装 ChatGPT 并登录，模型可用性和额度取决于账户。离线简聊使用本机 Qwen3-0.6B，适合短句。

语音仅用于聊天和受约束的动作。摄像头和麦克风按需开启。开启在线对话时，文字会交给模型。仅在信任当前任务时使用文字输入的完全访问模式。压缩包不含个人聊天、个人训练记录或账户凭据。

## 从代码构建

Git 仓库保留主程序、模型生成器、神经模拟器、核心测试和资源声明。另附的 **Xingya-4.4.1-source.zip** 包含完整实验输入、图谱、验证报告及固定版本的本地推理引擎源码。重建应用还需要上方的应用包提供模型与语音依赖。

在仓库根目录，使用已解压的同版本应用作资源来源。保留原应用，把它放在当前目录之外。

~~~sh
bash scripts/build-local.sh "/path/to/星芽.app"
SKIP_BUILD=1 bash QA/releaseBuild/verifyAll.sh local
~~~

如果使用下载的完整源码，将「星芽源码」和「星芽.app」放在同一层目录，进入「星芽源码」后执行下列命令。

~~~sh
shasum -a 256 -c SHA256SUMS
bash build.sh
~~~

## 代码地图

| 路径 | 内容 |
| --- | --- |
| [main.swift](main.swift) · [Interaction.swift](Interaction.swift) | 桌面窗口、对话和权限分流 |
| [Model](Model) · [Rig.swift](Rig.swift) · [Animate.swift](Animate.swift) | 三视图投影、皮肤绑定、关节和表情 |
| [Cortex](Cortex) · [RegionalController.swift](RegionalController.swift) | 区域脉冲网络、树突、胞体和意图读出 |
| [FlyWire](FlyWire) · [Connectome.swift](Connectome.swift) | 连接组、事件传播及转向反馈 |
| [QA](QA) · [BUILD.md](BUILD.md) | 测试入口、训练资料及复现实验 |

这些是工程仿真。公开连接组、合成区域网络和语言模型各自承担不同任务。实验的识别率、模型内部反应时间和真实对话耗时要分别解读。

## 资料和许可

保留各数据与依赖的原始署名和使用条件。详见 [FlyWire 说明](FlyWire/NOTICE.txt)、[MultiConn 图谱说明](HumanAtlas/NOTICE.md)、[骨骼来源](Osteology/README.md)、[文字笔画](StarWriting/NOTICE.md)、[本地语言模型与推理引擎](QA/localLanguage/LanguageKit/SOURCES.txt) 和 [字体声明](CircuitGhost-LICENSE.txt)。本项目随附的 FlyWire 数据限非商业用途。
