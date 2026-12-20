# 星芽　macOS 桌面伙伴工程 4.4.1

本目录对应 Swift / AppKit / SceneKit + C++17 的本机工程。双击随附应用即可使用。[使用说明](使用说明.md) 包含双语口令、权限及学习方法。[实验和局限](星芽-神经与性能.md) 汇总了测量方法和引用。源代码包保留可独立检查的图结构、动作训练样本、学习算法、模型参数及一组本机测试。

## 在这台 Mac 复建

解压后保持 `星芽源码` 目录与已经提供的 `星芽.app` 同级。在源代码目录执行以下命令。构建只写入当前源码目录里的新应用与 QA 子目录。保留上一级的发布应用。

```sh
bash build.sh
bash Preview/build.sh
codesign --verify --strict 星芽.app
SKIP_BUILD=1 bash QA/releaseBuild/verifyAll.sh local
```

如果把源代码移动到了别处，先执行 `export RESOURCE_DIR="/实际路径/星芽.app/Contents/Resources"`。请使用可信的随附版本。为减少重复，语音识别和合成权重、语音 Python 二进制依赖、离线聊天 GGUF 和已编译的推理帮助程序从该应用复用。脚本会校验离线语言模型摘要，在本机用 ad hoc 签名，不需要下载模型。脚本默认使用同级发布应用，也支持 `ASR_DIR`、`VOICE_DIR` 和 `LANGUAGE_CONTENTS`。定制路径要包含本工程所用的模型版本。

- 目标机器为 Intel Mac，开发环境为系统 Swift 5.8.1、Clang、SDK 13.3、macOS 26.2。依赖系统 AppKit、Vision、Metal、SceneKit、AVFoundation 及屏幕图形会话。应用包含 Intel 架构二进制，本次没有在其他电脑上验证。没有公证或开发者分发签名。
- 语音进程依赖 `/Library/Frameworks/Python.framework/Versions/3.11/bin/python3.11`。在线模式使用本机 `/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex` 及已有登录。文字模式默认完全访问。测试时请只运行验证入口，测试不需要实际摄像头、麦克风和在线工具。
- 本机简聊使用限定权限的独立进程。若也要重新编译 C++ 推理程序，需要 CMake。请先把发布应用内的 GGUF 复制至 `QA/localLanguage/LanguageKit/Contents/Resources/LocalLanguage/`，创建 `QA/localLanguage/LanguageKit/Contents/MacOS/`，再运行 `bash QA/localLanguage/LanguageKit/rebuild.sh` 与 `bash build.sh`。上游源码归档已随附，见 [离线引擎说明](QA/localLanguage/LanguageKit/README.md)。
- 日常构建直接使用处理好的 3D 网格、皮肤、字库及两个脑图。原始建模、转换、训练和离屏视频脚本有各自的外部依赖，例如 NumPy、FFmpeg 和公开数据库。归档保留了重要的输入、输出与说明，部分大型上游数据和实验性候选需要按原始来源另取。较早的测试日志反映各自的历史版本。
- `QA/releaseBuild/verifyAll.sh` 依次运行认知与交互、骨架行为、离线识别文本回放和本机简聊检查。相关日志在 `QA/mind`、`QA/releaseBuild` 和 `QA/spokenActions`。诊断入口使用独立模拟，不要与正常运行中的角色混淆。耗时会随硬件负载变化。

## 代码导航

| 位置 | 用途 |
|---|---|
| HandFormula、PathWords、PathPrompt、PathInstruction、PathStudio | 受限曲线语言、双语解析、模型编排、草稿确认和动作管理 |
| TwinFlight、PathRoom、PathTrialChecks | 双手实测、计划与实测图、离屏双臂与停止检查 |
| TemporalMind、InertiaChecks | 带上一步影响的学习与双模式回归 |
| DuetIdea、DuetTaste、DuetPreferences | 双手动作创作、显式反馈训练、可选持久化 |
| CreativeLanguage、DuetMind、ExperienceTrail、DuetTrialChecks | 创作、短期经验、下次练习与偏好控制、实际动作和回忆测试 |
| GestureJournal、GestureInteraction、GestureSequence、GestureMemoryRoom | 四类手势的短时顺序记忆与下一次预测 |
| DuetBodyCoordinator、MeasuredDuet | 编舞时的身体协调和方向测量 |
| GroundedRecall、RecallVocabulary、RecallRobust | 本机主动练习回顾和只读问句定位 |
| StarMind、StarCourse、StarFlight | 对未知作用的预测、探索与复核，投影和反馈，食指实测 |
| StarRoom、StarField、StarCoach、StarMission、StarTrialChecks | 星图操作、场景星环、学习与停止、聊天和语音入口、回归 |
| ArmStudyData、LearnedArmRig、LearnedArmMap、ArmReflex | 独立关节探索、手臂内部模型、跨手迁移和动作后更新 |
| ArmLearning、ArmInteraction、ArmJournal、ArmRoute、ArmPerformance | 在主线程调度与中断，手动保存模型，自主选题并记录实际食指位置 |
| SpatialIntent、ReachSpeech、ReachRoom、ArmLearningChecks | 解析几何、语音准备与明确直控、手动核对、集成试验 |
| main.swift、Pet.swift、Interaction.swift、FramePump.swift | 透明桌面窗口，菜单，主循环，渲染 |
| Connectome.swift、FlyWire、Cortex、HumanAtlas | 果蝇图、区域脉冲模拟、意向读出和短期预测 |
| SpinalCord.swift、Cerebellar.swift、Balance.swift、AfferentBridge.swift | 姿势、落脚点和感觉反馈 |
| Rig.swift、FacialResponse.swift、Skin、Model、Atlas、Osteology | 角色皮肤与骨架、骨骼图谱、网格和许可 |
| Motion.swift、EmbodiedMotor.swift、GoalSolver.swift、Blade.swift、RestPose.swift | 限幅动作参数、运动求解、剑与仰卧 |
| GreetingStudio.swift、GreetingImagination.swift、MotorLearning.swift、Practice.swift | 动作预测、实测和学习 |
| AutonomousMind.swift、Motivation.swift、InitiativePolicy.swift、TurnPolicy.swift | 目标选择、反馈更新和对话时机 |
| PersonalMotionMemory.swift、TeachingWords.swift、MotionAssociations.swift | 口令、动作习惯和顺序预测 |
| LiveReachController.swift、StarMotion.swift、AirPen.swift、AirInk.swift、StarWriting | 指尖跟随、写字和神经活动绘图 |
| LearnedStroke.swift、StrokeBook.swift、StrokeStudio.swift、StrokeRecall.swift、StrokeImagination.swift | 运动方程拟合、手写前缀匹配和组合 |
| Cortex/RewardSynapses.cpp、RewardLesson.swift、RewardView.swift、RewardInteraction.swift | 隔离的皮层试验、四组动作神经元、二值反馈和内存重置 |
| Cortex/RewardTransfer.cpp、PairStudy.swift、PairRehearsal.swift、PairJudge.swift | 两词拆分、独立骨架测量、组合迁移和规则重学 |
| LessonVoice.swift、RewardReflection.swift | 单次识音、反馈保护与选择说明 |
| EyeGlobeStudy.swift、Oculomotor.swift | 独立眼球与眼睑混合、实际食指目标 |
| Listen.swift、ASR、Voice、RapidSpeech.swift、ObjectStudy.swift、ArmDemonstration.swift | 本机听说、物品教学和双臂示范 |
| Astra.swift、DialogueSession.swift、LocalConversation.swift、LocalLanguageWorker.swift | 在线对话、工具隔离和本机简聊 |
| Relay、MotionRelay.swift、StarRequest.swift | 受限动作通道与命令行发送器 |

## 复验和二次开发

```sh
bash QA/starCourse/build.sh --fresh
bash QA/starMotor/build.sh --validation
bash QA/activeMindLab/replay.sh
shasum -a 256 -c QA/armPractice/frozen2.txt
bash QA/armPractice/curriculum.sh 24
bash QA/armPractice/reflex.sh --validation
bash QA/spatialGoal/vernacular/run.sh
bash QA/reachVoice/recheck/run.sh
DIRECT=1 bash QA/reachVoice/recheck/run.sh
bash QA/rewardSynapses/run.sh
bash QA/rewardSynapses/bridge.sh
bash QA/rewardTransfer/v3/run.sh
python3.11 QA/rewardTransfer/v3/analyse.py
bash QA/rewardTransfer/v3/bridge.sh
bash QA/pairJudge/run.sh --render --async
bash QA/phraseLesson/run.sh
bash QA/nextMove/run.sh
bash QA/hanziFull/extended/run.sh
python3.11 Relay/test.py
```

主程序启用 --verify-mind 时，全套测试在一次性目录内运行。普通启动不会自动训练手臂。调试者要单次静默预览，可以在主程序退出后执行 `open -g ./星芽.app --args --show-wings --demo-reach`。若她仍在空闲、未暂停主动行为、没有用户存档或交互，就会在另一副骨架上试动并自主选一条路线。在此过程中移动鼠标到角色上、打开聊天或进行干预，演示可能跳过。这次演示不会保存模型。

单次体验星风可在应用关闭后用 `open -g ./星芽.app --args --preview-left --show-wings --demo-star`。仅当角色空闲并满足演示条件时生效。星风独立环境、身体、对照试验分别在 QA/starCourse、QA/starMotor、QA/activeMindLab。QA/starRoom 和 QA/starField 是面板和场景的隔离试验。QA/windFilm 有本机导出动画的参数、源码和真实反馈，渲染重新运行模拟，不读取已有轨迹。3.9 的正式集成结果见 QA/mind/review39.log。复建时的随机活动可能改变具体试次和渲染速度。

QA/armPractice 保留了工作区调整和连续性错误的失败样本。QA/armFilm 含影片的控制器快照与四条音轨。QA/reachVoice 含合成录音、原始识别和不同版本的重新判定，重放转录无需模型或设备。QA/guide39 提供正式体验指南的离屏验收。完整播放测试依赖交付目录内的影片、海报和图片，将源码目录放在它们旁边再执行 `bash QA/guide39/test.sh`。

QA/rewardTransfer 中的初版、v2、v3 是独立实验快照，用于复现两次修改前后的差异。运行时使用 Cortex 中的 v3 实现。QA/rewardVoice 中的冻结语法和合成录音用于研究识音错误，正式路由见 LessonVoice.swift、RewardInteraction.swift 和 PairChecks.swift。QA/finalMotion/build.sh 只编译独立测量程序，显示测试需显式加 --show-test-body。QA/guide 测试依赖随附影片。

口令发送器可以在已打开的星芽上直接演示动作。详细用法见 [Relay/README.md](Relay/README.md)。

```sh
星芽.app/Contents/MacOS/XingyaCue --no-launch '用右手在空中写个星字'
```

输入框还支持受限运动轨迹，例如 `@motion tilt 0 2.6 0.4 0;left 0.1 2.3 0.94 0;wave 0.4 1.6 0.72 3;grin 0.2 2 0.8 0`。每段依次指定控制通道、开始秒、持续秒、幅度和周期数。周期为零表示平滑进入、保持和退出。最多 24 段，15 秒。运动解释器只接受指定控制量。直接执行任意脚本会失去这一保护。

[来源及实验](星芽-神经与性能.md) 与各子目录内的 NOTICE、LICENSE、SOURCES、COPYING 文件都应随对应资源保留。FlyWire 数据具有非商业条款。人体图谱与网格、字体笔画、语音模型、语言模型、引擎各有独立的使用条件。请参考 [FlyWire 署名](FlyWire/NOTICE.txt)、[人脑图谱](HumanAtlas/NOTICE.md)、[单字数据](StarWriting/NOTICE.md)、[骨骼](Osteology/README.md) 及 [形象制作](Skin/PROMPTS.md)。Compass.swift 部分参考 [CircuitGhost](https://github.com/CircuitGhost/drosophila-connectome-esp32/tree/d7bf293c7025daf6182c9b61c0c72e19b2956e8f)，随附原 MIT 许可证。

## 4.4 版增补

本次集成测试见 QA/mind/review44.log。旧版记录反映原始版本。QA/formula、QA/pathWords 和 QA/twoHands 分别验证曲线语言、自然语言和真实双臂。QA/pathBuild 保存两次在线编排结果和本机核验代码。QA/pathVoice、QA/pathLatency 包含碰撞例和提速负结果。QA/inertiaCourse 与 QA/temporalMindLab 保存合成世界、时序估计及控制对照。QA/guide44 是本机体验指南的验证工具。指南依赖发布目录中的相邻媒体。

自主双手创作与训练见 QA/duetIdea、QA/duetTaste，面板与影片分别见 QA/duetRoom 和 QA/duetFilm。用户主动启动的静默演示可在应用关闭后用 `open -g ./星芽.app --args --preview-left --show-wings --demo-duet`。已有手臂存档、暂停主动行为、传感器开启或用户干预均可能让此次演示跳过。

手势序列与观察面板可分别执行 `bash QA/gestureSequence/run.sh` 和 `bash QA/gestureRoom/run.sh`。眨眼与眼动组合回归可执行 `bash QA/motionBlink/run.sh`。QA/duetBody、QA/handDetail 与 QA/bodyDuetFilm 包含身体校准、手部细节及《星辉》的离屏复现实验。C++ 状态一致性与各负载计时见 QA/fastCortex。QA/presentation43 保留独立快照、两轮实际自有图层读回和未采用的候选。QA/manualFinish 保留手动结束语音时限试验。问句训练及对照在 QA/recallNet、QA/recallRobust、QA/reasonGround、QA/blind43 与 QA/conversation43。发布应用不依赖 E5 研究模型。

## 分区神经元与手势学习

QA/cellStudy、QA/ruleBrain、QA/sadlMotion、QA/speech44 的 README.md 分别介绍分区网络及训练、隐藏规则、指尖预测和合成语音。QA/playForecast、QA/playSense、QA/playStage、QA/playFlow 与 QA/playHand 覆盖猜拳、跟做、视觉输入、游戏状态和实际手部。QA/field44 保存冻结实验依赖的源码副本。正式应用只编译工程根目录的 Swift 文件和 Cortex、FlyWire。运行中的应用可从菜单进入神经元内部。退出后也能用 open -g ./星芽.app --args --show-cell --demo-cell 启动一次合成输入演示。


## 下颌与颈部更新

4.4.1 重新计算了下颌曲面、脸颊投影和颈部阴影，保留眼睛、嘴唇和关节名称。当前模型的正面和侧面图片在根目录。同机同角度的更新前后图片见 QA/jaw45/run。base 表示 4.4，b 表示 4.4.1。全身检查覆盖 9,526 帧。此前报告里的 4.4 为实验基线。

~~~sh
bash QA/jaw45/build.sh
bash QA/jaw45/render.sh live
~~~
