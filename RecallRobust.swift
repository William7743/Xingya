import Foundation

/// Closed set of read-only suggestions. The caller supplies evidence flags,
/// never a history, an executor or a mutation callback.
enum RecallRobust {
    enum Intent:String,CaseIterable { case recall, progress, why, explain, plan }
    enum Event:String,CaseIterable { case reach, path, duet, star, inertia }
    struct Context {
        let last:Event?
        let hasRationale:Bool
        let ratingCount:Int
        let hasPlan:Bool
        init(last:Event?=nil,hasRationale:Bool=false,ratingCount:Int=0,hasPlan:Bool=false) {
            self.last=last
            self.hasRationale=hasRationale
            self.ratingCount=ratingCount
            self.hasPlan=hasPlan
        }
    }

    // Cue boundaries are token boundaries in English and Unicode scalars in
    // Mandarin. A token may contribute to several concepts. Unknown words
    // contribute to the learned lexical projection but do not veto a question.
    enum Cue:Int,CaseIterable {
        case selfActor, speaker, own, other, userAct, group
        case what, how, why, yesno, ask, remember, conversational
        case recent, past, comparison, now, later, counterfactual, remote
        case art, original, body, route, reaching, wind, inertia, practice, event, doing, trial
        case detail, sequence, style, shape, measure, quality, change, pass, result, gained
        case reason, select, compose, decision
        case taste, fondness, alignment, approval, rated, userStyle
        case desire, intention, focus, attempt, prospect, futureActor
        case imperative, direct, repeatAction, mutate, addressMachine, negation, correction, judgment, compliment, reportSpeech, quotation
        case topicHistory, topicSystem, generic, unrelated, teaching, learningMethod, ability, asksUser
        case andThen, contrast, alternate
    }
    private static let terms:[(Cue,String)] = [
        (.selfActor,"你 您 你们 自己 you your yours yourself yourselves"),
        (.speaker,"我 我的 给我 让我 我们 我俩 i i'm i've i'd me my mine myself"),
        (.own,"自己 自主 自己的 自编 自创 你本人 你个人 独立 主动 亲自 你刚 你的 你上 你前 你最近 你自己 你打算 personally own yourself your independent independently autonomous autonomously self selfmade original solo"),
        (.other,"它们 他们 她们 对方 旁人 别人 同事 同学 邻居 学生 朋友 亲戚 家人 伙伴 弟弟 妹妹 叔叔 老师 主角 搭档 演员 角色 选手 人类 那个人 机器人 其他人 人家 第三者 he his him she her hers someone somebody other_people another_person teammate friend boyfriend girlfriend colleague pupil student performer dancer actor character teacher professor neighbor neighbour sister brother father mother daughter robot robots humans 舞者 歌手 观众 同伴 旁边的人 男孩 女孩 女生 男生 舞蹈家 教练 运动员 别人的 同桌 室友 模特 表演者 艺人 另外那个人 兄弟 姐姐 姐妹 我妈 我爸 我弟 隔壁 明星 某人 人物 第三方 第三人 someone_else participants coworkers partner kids children child people athlete audience actresses"),
        (.userAct,"我自己 我刚练 我练 我做 我跳 我刚跳 我刚做 我刚才做 我刚才跳 我上次做 我上次练 我的练习 我上次的 我这次做 评价我 评估我 我刚才练 我给自己 我表演 我演示 我排的 我编的 我编排 我录的 我自己跳 我想练 我打算 我准备 我该 我应该 我怎么 我能 我下次 我下一 我接下来 我已经 我上周 我当时 我的表演 我有进步 我的进步 我学 我和 my_own my_hand my_hands my_exercise my_practice my_training my_progress my_performance i_practiced i_practised i_made i_performed i_tried i_did i_chose i_went i_danced i_selected i_finished did_i my_last i_myself should_i could_i would_i can_i i_should i_want_to i_plan_to i_would_like_to how_am_i how_can_i my_next 我本人 我刚才 我的手 我在练 我刚 我跳过 我动作 我手上 你看我动 我做的 我今天练 我动的 我学到 我练过 我亲自 我不小心 我忘了自己 我用左 我用右 我双手 i_was_practicing i_was_dancing i_was_doing my_fingers my_arms i_moved my_exercises i_rehearsed my_lower my_session my_routine my_attempt"),
        (.group,"我们 咱俩 咱们 一起 双方 we our us ours we've"),
        (.what,"什么 啥 哪种 哪项 哪个 哪一 哪段 哪支 哪类 哪样 哪些 哪款 几种 哪套 哪招 干嘛 干啥 何种 怎样的 什么样 啥样 大致 具体 哪几 什么事 何处 what what's whats what'd what've which 有何 哪块 哪一点 哪几步 哪几个 哪一块 哪来的 哪来 何样 什么样子 玩的啥 来着 哪方面 anything whatd which_of"),
        (.how,"怎么 咋 如何 怎样 怎么样 多大 多准 多少 几个 多远 几笔 多好 多快 多久 哪儿 哪里 何时 何处 到哪 多顺 多稳 哪方面 准不准 how how's how'd how've where where's many much far close 几回 多长 几下 何种 多少次 哪儿来的 哪里来的 几步 怎样的"),
        (.why,"为什么 为啥 为何 凭什么 怎么会 何故 因何 出于 什么原因 基于什么 根据什么 是什么让 想听听原因 怎么就 何以 why why'd why's how_come what_made what_led what_inspired what_drove what_prompted what_influenced what_brought what_convinced what_got_you"),
        (.yesno,"吗 呢 嘛 了没 有没 有没有 有无 了没有 可否 是否 是不是 算不算 能否 对不对 好不好 行不行 成不成 稳不稳 准不准 对吗 记不记得 是吗 做完没 完成没 进步没 达标没 试过没 了么 啥样儿 如今 did do does have has had is isn't are was were any can could would will might 顺不顺 能不能 呢么 做好没 是否有 了吗 到位没有 顺不顺利 yep"),
        (.ask,"我想知道 想听 想问 我问 好奇 感兴趣 想了解 想弄清 能说 跟我说 给我说 跟我讲 告诉 解释一下 解释下 讲一讲 说说 谈谈 描述 总结 简述 复述 介绍 介绍下 聊聊 讲讲 讲一遍 说一下 讲一下 请问 想请教 能不能说 给我讲 请说 随口问 问一下 说清 说下 想听听 让我知道 tell describe explain say talk_me_through walk_me_through curious wondering wonder know wondered remind summarize summarise share recap give_me_a_summary would_like_to_know interested_in_hearing like_to_hear 说一说 听你 你说下 能分析 方便讲述 梳理 我想听 我想看看你是否 详细说 愿闻 想请你解释 评价一下 能看出来 我想请教 对我说 你记不记得 可不可以说 interested_in interested_to take_me_through sum_up break_down tell_us guide_me_through give_me_a_recap let_me_know"),
        (.remember,"复盘 回忆 回顾 回想 想起来 记得 还记不记得 记得吗 记不记得 有印象 印象 概括 概要 经过 经历 记录 小结 回放内容 recap recall remember recollect remembered review summary rundown look_back going_back remind remind_me refresh_my_memory"),
        (.conversational,"星芽 小星芽 我想 你觉得 你认为 根据 依据 好奇 请问 话说 看起来 有点 想听 我想想 哎呀 有没有办法 能不能 多说说 简单 hello hi hey xingya please think sense judging based according tell_me curious wondering"),
        (.recent,"刚才 刚刚 刚那 刚在 适才 方才 最近 近来 刚做 刚走 刚试 刚练 刚演 刚完成 刚跳 刚创 刚排 刚编 刚结束 刚学 刚用 刚才的 最后 最新 最后一 刚才那 这次 本次 这一轮 这轮 这一回 这回 这局 那轮 这一把 这把 这一次 现在回头 过去这 这几次 前面那 才做 眼前这 已经 just recently recent latest last lately earlier moment_ago moments_ago a_minute_ago this_time this_round past_few previous most_recent newest most_recently now_finished"),
        (.past,"上次 上一 上个 上回 上一回 先前 之前 前次 前一 前面 刚 过去 当时 以前 那时 那会 方才 过的 做了 练了 练过 选了 做过 试了 跳了 跳过 演了 完成了 看到了 看见了 所做 干了 试过 过什么 earlier before prior previously preceding past did finished completed chose selected tried made practiced practised rehearsed happened performed spent worked done just_played what_was what_were have_you_been had"),
        (.comparison,"相比 比起 比之 比刚 比上 比前 比原 比以 比过 跟上 和上 相较 较之 和之前 跟之前 前后 相比之下 比之前 差别 区别 对比 比较起来 变化 变得 有没有变 越来越 相对 同上 以往 两轮 上一轮 前几次 比这 compared compare comparing comparison since than better_than relative_to differences versus against your_last after_several from_before previously"),
        (.now,"这个 这段 那段 这支 那支 这样 那样 这么 那么 此时 刚才那个 你的动作 这条 这组 这场 那个 那条 那组 这一 那一 那套 这套 这种 那种 这回 这项 这份 当下 这一步 这么做 此次 this that these those it same particular specific particular_move the_one 那回 刚才的 那时候 我看 这波 刚刚结束 那阵子 这一下 那场 那次 刚刚 last_time_around a_few_minutes_ago"),
        (.later,"下一 接下来 下次 下回 下轮 下步 下一次 然后呢 接着 接下 去试 接下去 后续 之后 随后 待会 等会 等下 一会儿 下面 今后 以后 往后 再往下 再往后 再来一次练习 马上要 还想 还会 之后想 next upcoming following future afterward afterwards later after_that after_this ahead then_new another_session your_next up_next going_to"),
        (.counterfactual,"假如 如果 假设 要是 倘若 即使 设想一下 假定 万一 倘使 打个比方 当作 试想 要能 假装 想象 如果说 模拟一下 如果没有 if suppose assuming imagine hypothetical hypothetically pretend supposing unless what_if could_have would_have were_to might_have let's_say"),
        (.remote,"昨天 昨晚 明天 下个月 上个月 去年 今年 下周 上周 上个星期 星期 周末 以前那天 前天 前几天 早上 下午 今晚 今早 昨儿 历史上 这辈子 永远 将来 长期 一周 几周 几个月 上礼拜 一年前 yesterday tomorrow tonight last_night weekend weekends year month week monday tuesday wednesday thursday friday saturday sunday childhood lifelong forever weeks months years during_the_day"),
        (.art,"舞 编舞 双手舞 手舞 舞步 编曲 排舞 动作编排 自编舞 即兴 编排 双人 编舞动作 自创 独舞 原创舞 跳舞 你跳 你编 跳得 这支舞 跳的 dance dances dancing danced choreography choreograph choreographic choreographing choreographed improvise improvised improvisation ballet duet duets routine routines perform performing performance composition 起式 起势 编的舞 演的舞 舞动 自主编排 手部舞蹈 创编 表演的舞 整支舞 choreography_session solo_dance dancing_style"),
        (.original,"原创 编的 手编 自创 自编 编创 编了 编出 编排 现场编 即兴 创作 自主 设计 自己编 自己跳 自己排 新编 新舞 那套 舞蹈 排的 自己的舞 探索 创意 手舞 原创动作 original originals improvised improvising self_made self_designed independent independently composed created designed invented choreography choreographed routine duet spontaneous composition"),
        (.body,"手势 手指 左手 右手 两手 双手 两只手 两个手 掌心 手掌 手臂 胳膊 指尖 肩膀 肩 肘 身体 姿势 姿态 比划 比画 跳动 抬手 舞姿 手部 配合 协调 手型 hand hands fingertip fingertips finger fingers arms arm palm palms shoulder wrist elbow limb gesture gestures pose poses posture gesturing both_hands two_hand"),
        (.route,"路线 轨迹 路径 空间 走线 描线 线条 曲线 手绘 轨道 轨迹图 连线 运动路径 path paths route routes trace tracing traced trajectory trajectories curves curve line lines track tracking"),
        (.reaching,"伸手 伸臂 去够 触碰 够到 够到了 伸出去 伸向 伸出的 触到 伸手练习 reach reaching reached touching reach_training reach_exercise"),
        (.wind,"星风 星环 星星 星光 星图 星点 星子 送星 推星 送到环 环心 星球 目标环 惯性风 送星星 命中环 star stars wind starry gust ring starlight starfield"),
        (.inertia,"惯性 滞后 有惯性的 惯性星风 inertia inertial lagged"),
        (.practice,"练 训练 演练 练习 操练 排练 课 课程 功课 练手 熟悉 试练 学习 练舞课 尝试练 练过 练了 练的 练哪种 锻炼 练功 练习项目 练习内容 练得 排过 practice practices practised practiced practicing practise practising train trained training drill drills drilling exercise exercises exercised exercising rehearsal rehearsals rehearse rehearsed rehearsing workout workouts session sessions warmup warm_up learning"),
        (.event,"动作 手势 姿态 套路 动作组合 花样 那段 这段 那组 这组 比划 招式 项目 一招 举动 任务 目标 挑战 测试 项 活动 组合 手法 伸展 身体动作 运动 单元 这一套 这一段 movement movements move moves motion motions gesture gestures exercise task tasks activity activities routine routines pattern patterns sequence sequences choreography goal challenge challenges drills dance dances drill composition piece trial arrangement arrangements demonstration combination combinations 这次练的 上回练的 上一趟 手技 玩的 手的动作 dance_phrases hand_dances session skill"),
        (.doing,"做 在忙 忙了 发生 干嘛 干啥 干什么 干了 弄了 玩了 进行 搞了 忙着 实践 实际 做完 做了 实做 干的 试了 做过 锻炼 试过 练的 走了 选了 表演 进行的 what_did what_have what_were doing done happened did_you_do practiced worked working_on working play played been_up_to you_made tried performed went what_happened"),
        (.trial,"这轮 这次 这局 回合 一轮 一次 上次 上一 刚才 那次 那回 这一遍 尝试 又一段 这一段 这段 那段 那套 练完 排练 演练 练过 最近几次 完成的 挑战 任务 测试 试验 练习过程 上一场 attempt attempts attempted trial trials session sessions practice round rounds try last_one last_time run runs challenge exercise task goal test effort efforts performance performances sequence routine 前一趟 本次 最后一次 这一路 最近几回 skill skills repeated_action latest_trial"),
        (.detail,"内容 具体 细节 大致 大概 哪几个 哪部分 哪几 部分 每个 各自 分别 两只手 左右手 各做 都有 都做 包括 涉及 组成 构成 组合 哪样 练什么 练啥 干嘛 干啥 做什么 做了什么 是什么 哪个项目 一套 发生经过 detail details specific exactly include included involved involve contain contained consist consisted parts individual each actually summary recap break_down tell_me_about components elements describe walk_me_through"),
        (.sequence,"开头 开始 结尾 末尾 结束 收尾 最后 顺序 顺着 怎么走 到底是 整段 整个 过程 最初 从头到尾 先后 先做 后做 各自 分别 一开始 第一段 组合 连起来 接着做 哪几步 怎么动 两边 上半段 下半段 sequence order order_of first_then start_to_finish opening beginning end ending finish through step steps across part parts during from_start throughout each_hand stage stages put_together"),
        (.style,"风格 类型 种类 哪种 样式 什么样 啥样 款式 哪类 哪一类 哪样 什么类型 特点 特色 特征 感觉 形式 氛围 审美 取向 动感 力度 节奏 特性 幅度 速度 方向 深度 镜像 舞步 这款 模式 高低 快慢 风味 花样 style styles kind kinds type types sort sorts character flavor flavour quality_of_movement feel feeling shape shapes tempo rhythm pace size size_of_movement direction speed amplitude movement_style style_of_dance features traits pattern characteristics expressive mood tendencies aesthetic aesthetics"),
        (.shape,"起势 收势 开头 手法 姿势 造型 走向 轨道 轨迹 形状 路线 曲线 先后 顺序 节奏 组合 结尾 排列 手掌 变化 旋转 走法 这么动 那么动 手部 结构 动作路线 编排 形态 路径 pattern patterns shapes shape curves form structure opening moment closing grouping path positions style gesture posture sequence direction tempo rhythm rhythmical arrangement start ending beginning coordinate movement"),
        (.measure,"误差 距离 差距 偏差 偏离 位置 偏了 接近 准 瞄准 准确 精度 偏得 碰到 目标 命中 达到 到位 稳 稳定 几笔 笔数 多少笔 多少次 还差 差多少 千分 米 毫米 准确性 读数 对准 精确 偏离程度 偏了多少 追踪 一共 花了 用了 结果 指标 成绩 表现数据 轨迹质量 动作质量 accuracy accurate accurately aim error errors deviation miss missed close closer distance gap position positions target targets smoothness precision precise precisely coordination coordinate coordinated steadiness stability strokes stroke measurement measured numbers results alignment tracking far off_target near line_up stayed_on 重合 偏离了 命中率 做准 左右手 配合度 路径误差 手眼协调 稳定性 配合情况 控制效果 快慢 跟上 偏移 收尾 送到 差得 够到 误差多少 coordinating timing execution smooth matching hit reach error_rate finish_stats"),
        (.quality,"表现 表现得 做得 练得 练得好不好 效果 成效 情况 水平 结果 整体 实际 怎样 怎么样 如何 咋样 好不好 多好 多准 准确度 流畅 平顺 平稳 稳定 顺畅 协调 配合 速度 幅度 准头 专心 熟练 顺利 干得 跳得 完成得 成功率 表现如何 质量 手感 顺不顺 稳不稳 达标 一致 控制 状态 完成度 准不准 进度 厉害 可靠 well good quality performance outcome smoothly smooth consistent consistently feel steady coordination went work_out turn_out turned_out how_well how_was how_were how_good how_accurate how_close fare fared managed accuracy compare comparing effective effectively results improve improvement precision successful get_on handling control controlled coordinated 差得 进展 顺畅度 达没达到 跟上 满意 准确程度 称心 强 顺序有误 到位 完成程度 是否顺利 progress execution performed execute completed active perform well_controlled changed result pleased satisfied"),
        (.change,"进步 提高 改善 进展 提升 顺手 更稳 更顺 更好 更快 更准 更清楚 更流畅 熟练 长进 变好 变准 好些 变得 改变 退步 变化 变差 不同 相比 好点 更熟 更强 更加 有变化 好多 比以往 更新 进展如何 起色 长本事 差异 改进 新收获 进步了 better gotten_better get_better better_than worse steadier faster smoother closer sharper improve improved improving improvement progress advance advanced advancing changes change different advancement difference gains further consistent more_accurate any_better become_better get_any_better getting_better learn_anything_new 进步点 对照 差距 连贯 熟练了 进步多大 变化如何 变化大吗 差得 顺畅了 变小 小一点 稳定性 changed coordinate more_fluently previous_attempt how_close stronger gain gained"),
        (.pass,"完成 做完 做到 做成 达成 搞定 通过 成功 失败 失误 出错 做对 达标 过关 合格 顺利 到位 到达 完成度 送达 结束 做好了 接住 试成 实现 达到 够到 触到 结果怎么样 达成度 命中 finish finished succeed succeeded success successful successfully failure fail failed manage managed reach_goal complete complete_it completed completion end land pass passed hit match accomplish achieved make_it through_it pull_it_off pull_off missed"),
        (.result,"结果 成果 成绩 效果 结果如何 练完 结束后 得怎么样 收获 怎样 如何 表现 状况 状态 做完 成功 效果如何 成效 质量 完成度 进展 how_did results result outcome success performance work_out went fare go turn_out get_on go_for_you how_was how_is how_about"),
        (.gained,"学到 学会 收获 掌握 发现 领悟 长进 进步了 提高了 变得 学得 经验 新发现 懂了 有什么变化 得到什么 learn learned learnt discovered discover discovery tell_any_difference gain gained progress improve new_skill figured_out"),
        (.reason,"原因 动机 理由 灵感 想法从 出于 为什么 为啥 依据 根据 促使 倾向于 考虑 考量 背后 本意 初衷 出发点 看中 由来 来自 来源 从哪 想出来 怎么想到 怎么想出来 想的 打动 吸引 推动 依据什么 出于什么 目的 讲究 影响 启发 构思 决定因素 想到 让你选 reason reasons why reasoning rationale motive motivation decision behind basis source inspiration inspire inspired influence influenced purpose drove motivated led lead prompted prompt came_up come_up idea_for thoughts_behind decide guide guided factor factors thinking_behind what_made appealed appeal_to_you settle_on how_come 思路 哪来的 灵感来源 决策 怎么挑选 背后的逻辑 选择的原因 设计逻辑 这样设计 动作安排 起因 灵感从 选它 偏要 选这个 你会选 排成 reason_for reasons_for why_this why_that idea_behind decide_between"),
        (.select,"选 挑 看中 取舍 用这 用那 选择 选中 决定用 挑的 比较之后 决定采用 挑选 决定 选了 哪一套 这一套 这样做 这么做 那么做 跳成这样 这样跳 这样编 这样动 这样安排 这么跳 设计 挑中 入选 采用 定下来 安排 编排 部分一起 把手 choose chose chosen choosing selection select selected selecting pick picked picking particular decide decided decision settle settled opt opted favor favour went_with go_with that_move this_dance do_it_this_way choose_to find_the_pattern 选它 那支舞 选这 编成 为什么选 选用 之所以 挑它 选定 挑这个 决定跳 安排这个 选做 考量 这样起头"),
        (.compose,"编 编排 自创 设计 创作 构思 编出来 想出来 想到 排的 排舞 组合 这段舞 跳 那样跳 这么编 即兴 编写动作 设计的 灵感 想法 成形 设计思路 规划 路线 创造 这么动 那么做 make_up compose composed composing arrange arrangement arranged create created design designed develop invent invented inventing put_together choreograph choreographed choreographing came_up come_up improvise improvised"),
        (.decision,"而不是 没选 而非 挑中 选中 选了 选择了 决定了 取舍 偏偏 这个而 这一段而 比起别的 相比别的 依据什么 怎么想的 最终 为何要 决定把 挑出来 选用 决定下来 比较 候选 首选 决定采用 instead_of rather_than choose_over over_the_others particular decide_on decision selection alternative picked chosen ended_up settle_on settled_on opted_for go_with chose selected why_this why_that"),
        (.taste,"口味 喜好 偏好 倾向 品味 兴趣 审美 爱好 偏爱 合心意 欢心 中意 取向 对胃口 胃口 合我 审美观 喜爱的 品位 偏向 喜欢看 更爱 爱看 想看的 风格喜好 偏好的 喜欢的 有好感 taste tastes preference preferences favorite favorites favourite favourites fond fondness tendency tendencies preferred like_best liking enjoy_most aesthetic aesthetics preference_for appealed_to_me into drawn_to appeals_to_me"),
        (.fondness,"喜欢 爱看 喜爱 偏爱 更爱 比较爱 偏向 欣赏 中意 合 适合 讨喜 爱看的 想看 喜欢看 更喜欢 乐意看 常喜欢 更中意 合适 期待 愿意看 接受度 感兴趣 买账 青睐 感到满意 反应好 最爱 enjoy enjoyed enjoys like prefer prefers preferred preference love loves favor favors favour gravitate drawn interested respond react favorably favourably better_received suit suits fit fits appeal appealing into appreciate typically_enjoy positive_reaction 审美 比较欣赏 对胃口 更合我口味 爱的 认同 好感 在意 好评 赞赏 更愿意看 我倾向 preferences favored favoured liked liked_most appreciative resonate resonated enjoy_most fond"),
        (.alignment,"适合我 合口味 让我喜欢 更对 我会喜欢 我喜欢什么 我的口味 符合 让我满意 对我胃口 合我的 适合 比较喜欢 特别喜欢 喜欢哪 我偏好 喜欢的动作 想看的 对我来说 比较中意 讨我 比较欣赏 中意 欣赏 更符合 what_i_like i_like i_prefer i_enjoy my_preferences my_tastes my_taste i_tend i_favor i_favour i_love me_best for_me appeal_to_me fits_me suits_me i_respond respond_to i_usually my_favorite my_favourite am_i_into"),
        (.approval,"评价 评分 反馈 打分 分数 好评 评过 评的 评了 喜好数据 点赞 喜欢过 印象 称赞 喜欢还是不喜欢 满意度 反应 肯定 我给的 评价过 给过 表态 称赞过 feedback rating ratings rated score scores scored scoring graded grading votes reaction reactions review reviews approval liked likes dislikes responded responded_to favorable favourable comments compliments responded_well 我赞同 意见 看法 态度 喜好反馈 评价里 反馈中 打过分 评过分 评判 我评 我的看法 喜不喜欢 我给你 我的认可 personal_ratings favorable_feedback approved marked past_feedback"),
        (.rated,"根据我的 按我 照我 依据我 看我 从我 根据我 听我 我对 我给 我之前给 我先前 我过去 我为 评过 评的 评价过 我点 我打分 评价中 反馈里 评价里 你学到 你看出 看出来 知道我 你知道 推测 判断 推断 从这些 learned_from noticed based_on from_my judging_by given_my according_to feedback ratings scores votes review scored rated comments inferred deduced learned figured_out think_i found_that picked_up"),
        (.userStyle,"我的舞蹈偏好 我的舞蹈口味 我的舞 我的编舞 我的风格 我的喜好 我的偏好 我的口味 我的动作偏好 我喜欢 我更喜欢 我偏爱 我常 我更爱 我喜欢哪 我最喜欢 我平时 我通常 我比较 喜欢哪种 我偏好 我欣赏 对我 我最中意 我爱看 my_taste my_preferences my_dance my_style my_favorite my_favourite my_preference my_likes my_feedback my_ratings what_i do_i am_i i_usually appeal_to_me suits_me for_me what_i_like"),
        (.desire,"想 想练 想要 还想 愿意 希望 乐意 想再 刚想到 感兴趣 想尝试 想接着 想挑战 想学 想继续 想去 动心 准备 有兴趣 想试 想出 期待 想把 心里 想做 要练 想给自己 want wants wanting hope hopes hoping wish wishes interested feel_like prefer would_like would_you_like care_to keen eager would_you_choose wanted look_forward fancy inspired_to like_to 你最希望 你下一 你正想 你更想 想去学 你还会选 有意愿 想着 还希望 your_plans plans_for you_like_to you_would_like you_hope like_to_try hoping_to prefer_to planning_to"),
        (.intention,"打算 计划 准备 规划 预备 考虑 安排 准备好 想法 主意 新主意 心思 有什么想法 目标 下一步 设想 决定 接下来怎么 将要 想试的 你要 想好 想尝试的 提议 新点子 点子 你会 接下来要 后续挑战 练习计划 plan plans planning intention intentions intend intending intended purpose idea ideas thought thoughts suggestion suggestions aim aims goal next_step interested considering thinking_of thinking_about proposal propose planned objective decision agenda expect in_mind your_idea 以后练 新方向 打算练 想尝试 预想 你会选 训练重点 你愿意 期待 下一个目标 初步设想 you_thinking you_would_like next_experiment future_exercise planning_to going_to work_on_next"),
        (.focus,"重点 方向 哪方面 优先 想专门 想加强 改进 加强 提升 一步 练哪方面 目标 有什么新 关注 集中 针对 挑战 尝试 想改 改善 展开 练什么 打算怎么 新动作 练习内容 focus emphasize emphasis put_effort practice_goal next_goal priority prioritize concentrate improve work_on change try_next learn_next put_your_attention"),
        (.attempt,"练 试试 尝试 试一试 试 探索 练点 学 挑战 改进 练习 编 练习一下 打算做 体验 克服 玩 创作 实验 想做 动手 新的动作 做 做什么 干什么 干啥 试着 设计 try trying explore exploring tackle work_on rehearse train learn attempt practice practise study experiment improve do_next do_after do_something test take_on challenge want_to_do going_to_do give_a_try"),
        (.prospect,"下一 接下来 打算 计划 准备 新点子 新主意 新计划 接着练 目标 下一项 预备 往后 下一招 新挑战 还想 想学 还准备 下一支 你会想 还会想 想好 想尝试 想试 想练 哪个挑战 哪种新 之后想 做点啥 next_time what_next upcoming next plan agenda plans going_to intent intention want_to try_next going_forward want_to_try would_like_to what_now what's_next another_goal mind_doing 下回 下一趟 下场 下一局 这次以后 自己接下来 再挑战 下一次要 待会再 准备练 最期待 有什么想法 next_round separately keen_to hoping_to do_next subsequent"),
        (.futureActor,"你想 你还想 你最想 你要 你打算 你会 你准备 你现在想 你的下 你下 你接下来 你计划 你想不想 你会想 你想好 你的打算 自己想 自己打算 还想 想做 想试 想练 想挑战 想再 想尝试 准备做 准备练 下一步想 接下来想 下回想 you_want you_plan you're_planning you_intend you_like_to would_you_like would_you_want you_thinking you_planning you_going you_have_in_mind you_hoping you_keen you_interested your_next your_plan your_idea in_mind"),
        (.imperative,"请你做 给我演 给我跳 给我来 帮我 帮忙 让我看看 看一遍 做给我 跳给我 展示 演示一下 演一遍 重演 重新来 重新跳 重做 重放 重复动作 继续跳 跳一遍 做一遍 试一遍 模仿 动起来 立刻 马上去 现在就 现在做 开始做 做一次 再次做 去做 去跳 照着做 试试你 你来做 就做吧 跳吧 做吧 练吧 试吧 别动 站起来 抬手 伸出 挥手 收手 转身 靠近 走过来 把手放 演给 握拳 抬起 放下 双手抬 起立 打个招呼 停在 退后 show_me demonstrate repeat replay reenact reproduce redo perform_for dance_for_me give_me_a_dance give_me_another let_me_see let_me_watch let's_try let_us_try try_it do_it_now do_that_again do_this_again take_a_bow raise lift wave turn_around shake lower stand_up stretch_out sit_down point_at one_more_time again_please now_do please_try try_your give_it_a_try go_ahead do_another act_out do_it_for_me 看看我 看向我 看我这边 照我做 回原位 注视 手举 再练练 重复一下 快做 收回来 收起手 点点头 举起来 恢复原状 收回去 练一次 像我这样 换一支 换一段 快去 起身 开始跳 做一段 编一段 以后就 把这个 跟着跳 试试刚才 做给 重复之前 挥挥手 赶紧 示范 演示给我 nod grin crouch jump dance_now run_it put_your perform_now give_a_demonstration try_another begin_a make_it_happen clap lie_down look_at_me put_down"),
        (.direct,"请给 做个 编个 设计个 跳个 跳一支 跳一段 去练 现在开始 换一 用这个 让我看 能不能跳 能跳 能做 帮我练 做出来 试一下 看看效果 排一支 来一段 来个 动一下 为我 做同样 遍给我 来一遍 给我做 一次给我 别练 结束练习 要你做 干起来 你去 我想看 我想让你 先做 请做 make_me make_a_dance pick_a perform_the perform_it dance_it dance_the do_the show_us let_me try_the try_one do_this do_that do_it practice_the start_the continue_now could_we can_we would_you_do will_you_do can_you_do could_you_do could_you_perform can_you_perform can_you_dance can_you_create would_you_dance teach_me give_me_an imitate copy stage_a perform_again practice_it let's_practice i_want_you_to i'd_like_you_to"),
        (.repeatAction,"再来一次 再来一遍 重新演 重练 再做一遍 展示给 演示给 演给我 下一步去 立刻执行 直接开始 做给 挥一下 来一首 表演一次 跳给 重新演示 照做 复现 跟着我 继续刚才 一遍让我 一遍给 原样跳 照你说的 试试想法 换只手试 回到原位 停下来 先停 again_now once_more do_over repeat_it repeat_that repeat_the try_again try_that do_one_more make_another watch_you rehearse_it perform_this play_it_again rerun replay_it start_now act_on act_on_it show_that show_what"),
        (.mutate,"保存 记住 清空 清除 删除 写入 添加 更新设置 运行 打开 修改 改成 发送 转发 重置 退出 结束程序 关闭 关掉 清理 取消 启动 禁用 启用 切换 忘掉 忘记 删掉 撤销 重设 立刻恢复 消除 开启 帮我改 放音乐 暂停 拷贝 下载 安装 上传 播放 留存 记录下来 去掉 移除 重启 隐藏 复制 存到 推送 保存到 消息 save delete remove erase forget reset update store upload clear disable enable activate launch send execute run_the_code play_the open start_up shut_down quit stop replace overwrite install export download access share_with publish pause cancel change_my change_the_settings change_your_preferences turn_off turn_on record_this remember_my_preference 执行命令 执行程序 执行一下 执行代码 导入 导出 表格 取消掉 关闭窗口 返回桌面 close_app close_the close_it turn_the start_over clear_history"),
        (.addressMachine,"电脑 手机 浏览器 应用 窗口 麦克风 摄像头 相机 权限 传感器 文件夹 文件 程序 硬盘 存储 云端 磁盘 系统 终端 按钮 面板 开关 快捷键 插件 日志 设备 联网 截图 提示词 电脑桌面 聊天记录 应用程序 computer device window screen operating_system app application setting settings microphone camera sensor sensors file files folder password permission permissions desktop plugin terminal shortcut menu button volume disk cloud software browser"),
        (.negation,"不要 不必 不需要 不是 不准 不许 不可以 不要再 不用 停止 禁止 拒绝 不想 不问 不关心 别再 没有问 并非 并不 从没 不说 不提 请勿 没必要 没有必要 没能 没有让 没叫 没让 否定 没要求 不愿 毫无 才没有 撤回 并没有 不喜欢 不爱 不打算 还没有 无法 没练 没干 不是问 没做 没跳 不想要 没跳过 do_not won't don't don'ts didn't isn't not never no cannot unable without hardly couldn't shouldn't wouldn't don't_want refuse aren't wasn't wasn't_asking don't_ask not_asking not_interested wasn't_talking no_need avoid deny didn't_ask can't didn't_like dislike not_my cannot_have i_never not_about 我没问 完全没 前面没 不必说 你不要 不谈 不想知道 并不想 我没让 我没要求 没有要你 别问 别讲 别忘 别解释 别回答 别复盘 别回顾 别记 别去 别动 不要讲 别管 我不关心 我不希望 没有进步 没有改善 没有练习 没有做完"),
        (.correction,"说错 弄错 改口 更正 纠正 错了 不对 误会 我的意思是 问错 误触 听错 误听 错误识别 误操作 根本没有 认错 说反 不是说 我不是要 不是这个 玩笑 kidding joking mistaken accidental accident accidentally misheard misunderstood incorrectly wrong_question wrong_one mistake don't_mean incorrect 而不是问 误解 更改 撤回"),
        (.judgment,"我喜欢这 我喜欢那 我喜欢刚 我很喜欢 我爱这 我不喜欢 我太喜欢 我更喜欢刚 我比较喜欢刚 我讨厌 不喜欢 很棒 好棒 太棒 很好 真好 真棒 太好 太差 糟糕 不太喜欢 奖励 鼓励 夸你 奖赏 奖品 我给这 我给你分 我给你一 真不错 挺不错 不错呀 漂亮 厉害呀 干得漂亮 太妙 还不错 表扬 我喜欢的就是 你比以前强 喜欢这支 喜欢这段 喜欢这套 更喜欢那 感觉不错 i_hated i_love_this i_love_that i_like_this i_like_that i_like_your i_really_like i'd_rate i_give_you i_would_rate i_hate i_didn't_like i_did_not_like you_did_great you_did_well i_am_giving i'm_giving i'll_give gets_my_vote reward rewards praise deserves_a_rate deserve_a_star good_job great_job well_done nicely_done ten_out_of score_you i_rate_this 奖励你 我给好评 我很满意 非常漂亮 我更爱这个 我就特别喜欢 这次表现挺 你很棒 打满分 这次很好 特别喜欢 真的不错 这才是 棒极了 爱了 i_just_loved i_really_liked i_give_this i_would_give i_enjoyed_this nice_work looks_great really_good i_want_to_reward"),
        (.compliment,"很棒 还好呢 跳得好 干得好 做得好 非常好 漂亮 继续加油 加油 优秀 干得不错 练得不错 更好呢 进步真 进步很 进步好 明显多了 太赞 真厉害 真稳 好看 我喜欢 你真棒 真漂亮 有进步了 满意 非常 喜爱这段 厉害 多了 帅气 完美 好极 表现不错 给你点赞 great nice excellent beautiful lovely amazing wonderful awesome bad loved disliked hated fantastic incredible brilliant gorgeous deserves praise impressive proud terrific terrible much_better congratulations congrats good_work 准多了 很喜欢 太喜欢 刚才很好 好评 特别喜欢 挺喜欢 夸你 你真 进步了呢 变好了呢"),
        (.reportSpeech,"他说 她说 他们说 提到 说过 刚才说 说了什么 说了啥 聊过 聊了 刚聊 讨论 对话 聊天 转述 台词 引用 配音 引号 这句话 原话 这句 字幕 录音 抄下来 复述一遍 读出来 念出来 读一遍 朗读 描写 按原话 翻译 翻成 怎么说成 原文 文章 句子 问候 说出口 写下来 讲故事 角色扮演 短剧 我说的 当时说 翻译成 我问了 英文怎么 中文怎么 translate translation quoted quoting quote phrase sentence dialogue script playwrite text write read_aloud said say_that say_this told talked talk_about chat chatting conversation discussed discussion spoke spoken word words question_heard asked_me asked_you asked_her asked_him asked_them someone_asked speech novel story line_in_the repeat_after_me responded replied speaking chat_history answer_i_gave"),
        (.quotation,"翻译 转述 引号 直接引语 引用 台词 朗读 念出 翻成 复述原话 照着说 引语 拼写 原封不动 配音 quote quotation translate translating translated translation recite verbatim quoted transcribe transcript says narrate narration subtitle example_sentence spelling"),
        (.topicHistory,"记忆 聊天 谈话 回答 对话 消息 提过 谈论 说话 内容历史 笔记 前言 昨天 提到 回复 说了 聊的 聊过 讨论 说过 帖子 名字 身份 前天 之前讲的 我问过 过去的消息 说的话 聊天史 说的是 说的那句 chat history conversation transcript message messages reply answer discuss discussing mentioned talk_about talked_about conversation_history did_we_talk did_you_tell did_i_say did_you_say texted discussed spoken shared_with_you"),
        (.topicSystem,"记忆体 内存 磁盘 多大空间 数据库 权限 隐私 数据安全 保存在哪 存在哪 存储 代码 训练集 机器学习 项目代码 代码库 算法 参数 公式 源码 脚本 编译 编程 程序 正弦 函数 方程 矩阵 模型 模型训练 逆解 神经 技术 滤波 控制器 日志 模块 崩溃 网络 语音识别 识别 输入法 系统 性能 延迟 毫秒 速度优化 硬件 处理器 自动功能 自动编舞 后台 自动动作 算力 机制 数学 原理 聊天机器人 误触 语音 监听 错误提示 工程 版本 接口 操作系统 model models code programming source file script data dataset parameters weight weights algorithm algorithms neural network solver kinematics inverse trigonometry sine function functions source_code swift python compile compiled build api memory_usage memory_did training_data processing storage disk logs data_usage ram cpu gpu framework device computer logic learning_algorithm implementation safety privacy private information saved recorded database overwrite data_collection automatic automatic_movement disable voice recognition safe dangerous secure latency runtime speedup program usage simulator system autonomous_mode sourcecode 音频 采样 文件 导出 表格 频率 训练数据 数据量 数据 控制台 内部 运行速度 存取 输入输出 阈值 占用 应用软件 算法原理 开发者 调试 功能开关 语音助手 运行环境 audio support_requests system_preferences training_samples architecture storage_runtime automatic_app debug technical_file technical network_latency telemetry"),
        (.generic,"科普 知识 为什么要学 有什么好处 一般来说 通常来说 通常的 怎样才能 如何才能 怎么才能 应该怎么 有哪些方法 怎么学习 学习方法 怎么才能学 基本功 入门 教程 教材 教学 原理 含义 意义 定义 所有人 一般人 人们 传统 文化 历史 舞种 分为 起源 发展史 什么意思 假设 是干什么的 why_do_people how_do_people definition define meaning mean_by history_of culture cultural traditional historical in_general generally_speaking tips tutorial tutorials instructions learn_to_dance how_can_i how_should what_is_a what_are_the_types human_society art_form artform advice examples explain_the_concept common_types theory important 动作学习 这是什么意思 都是什么意思 运动常识 体能 训练方法 分哪几类 学习舞蹈 主要区别 学舞方法 舞蹈理论 基础知识 舞蹈有哪些 舞蹈流派 起什么作用 为何能 你怎么学 舞蹈训练有什么 用途 相关知识 practice_mean job history importance common_uses examples_of human_dance"),
        (.unrelated,"天气 音乐 歌曲 唱歌 弹琴 钢琴 电影 小说 影视 故事 书本 棋 棋局 比赛 体育 健身 减肥 出门 户外 旅游 假期 城市 阳光 太阳 太空 想吃 食物 菜谱 咖啡 早餐 午饭 菜色 颜色 服装 穿搭 餐馆 蛋糕 冰淇淋 手表 睡觉 无聊 疲惫 心情 生气 炎热 生日 照片 海报 游戏 商店 购买 明星 新聞 新闻 会议 工作报告 报告 周报 作业 数学 英语 考试 琴 读书 学校 喝茶 身体健康 疼痛 安全问题 朋友 烹饪 睡眠 舞台剧 英文 中文 花粉 烧烤 爱情 恋爱 论文 股票 交通 社交 卡路里 训练计划表 music song video film movie book novel movies piano guitar math maths homework cooking breakfast dinner lunch recipe coffee food holiday vacation career report document meeting project office language grammar school team basketball football tennis chess game sport reading english spanish french literature artwork color colour favorite_food travel weekend hobbies hobby schedule exam lesson lesson_plan pets garden weather rain news outside shopping cat dog season allergy bored boring sleepy tired emotional happy sad acting art dream birthday colors colours outfit dishes sports meditation weightlifting gym workout_plan fitness pain 视频 书籍 足球 攻略 球赛 竞赛 打球 编程 语言课 口语课 报表 音乐剧 歌里 唱法 书法 歌声 话题 锻炼身体 体重 饮食 家里 在家 力量训练 拉伸 饭 休息 单词 外语 学英语 拼写 琴艺 球类 孩子 耳机 游戏里 春天 做菜 买菜 原著 演唱 会计 数学题 马拉松 天气预报 后天 paper books songs films drawing novels dates date job coding programming soccer games singing shows joke jokes day stories business work_report production_audio mandarin lunchtime music_style languages mind_reading rest_health ballet_history"),
        (.teaching,"我教 我训练你 我给你教 教过 教了 教的东西 学过多少 记得多少 学了多少次 次数记录 多少条 多少个动作 上课 你教我 教教 怎么教 教你 训练次数 学会几个 多少种动作 一共几次 教学示范 how_many_dances how_many_examples how_many_moves how_many_times taught teaching teach i_trained trainings lessons i_taught_you did_i_teach did_you_remember_me"),
        (.learningMethod,"如何学习 怎样学习 靠什么学 怎么学习 怎么学会 怎么训练 如何训练 怎样训练 什么时候学会 学习方式 模仿能力 什么模型 为什么能 能不能学 怎么记住 学习原理 怎样才能 怎么知道 如何知道 从哪里学 how_do_you_learn how_do_you_remember how_do_you_know how_did_you_learn how_are_you_trained why_can_you how_can_a how_is_the_model training_method how_would_one where_did_you_learn who_taught"),
        (.ability,"你能帮 你会做 你会跳 你能做 你能跳 你可以跳 你有没有能力 能做什么 能跳什么 会做什么 会跳什么 能力 能学什么 你懂不懂 擅长 喜欢我 你偏好 你更喜欢 你想让我 你自己的喜好 你爱 你觉得无聊 能否帮 are_you_able capable can_you_dance can_you_make can_you_do do_you_know_how can_you_perform do_you_like do_you_prefer do_you_enjoy do_you_love do_you_wish your_taste your_preferences your_favorite your_favourite your_hobby you_enjoy you_prefer you_like_my you_like_this you_like_that tired_of 自己喜欢 自己更喜欢 你自己爱 你觉得你喜欢 你有没有喜欢 喜欢做什么 能学几种 你能预测 你能知道 会不会跳 你能不能跳 怎么学到 练不练 你准备好了 can_you_predict able_to_predict predict_my read_my_thoughts do_you_know_any"),
        (.asksUser,"我接下来 我下一步 我接着 我下次 我该 我将要 我想试 我想尝试 我想练 让我练 我应该 帮我选 给我建议 你觉得我该 我该如何 推荐我 适合我练 怎么教我 想要我 个人训练 真实身体 我能试 should_i would_i want_me_to me_to_do i_do_next i_try_next my_next advise_me teach_me i_practice_next you_suggest_i should_we i_should what_should_i recommend_me my_progress i_am_doing did_i_do did_i_finish did_i_get did_i_perform"),
        (.andThen,"顺便 然后 同时 并且 而且 接着再 之后再 紧接着 然后再 还有就是 另外 顺手 之后就 再去 再帮 再把 并把 再请 并让 并在 以及 再给 一边 直接去 and_then then_do then_try also_do after_that_do then_play and_do and_repeat and_show and_give and_save and_forget and_stop also_dance and_open and_run and_please and_tell and_try and_delete and_replay while_you 先说 之后开始 答完 说完以后 回答后 继续给 另外再 以及再 顺带 边回答 再点 然后把 并再 继续练啊 再开始 还要 并执行 go_ahead and_afterwards then_run then_nod then_dance and_move then_move then_begin then_start now_start start_over then_give now_repeat now_move afterwards_try"),
        (.contrast,"而不是 并不是 而非 没看清 没看到 没听清 没看见 没留意 错过 没赶上 之前没 还没开始 没注意 看漏 没看到开头 还未开始 开始之前 我不太明白 我不明白 听不懂 没有看到 没有看清 而不 instead_of rather_than as_opposed_to before_you_start missed_the i_missed missed_it didn't_see did_not_see didn't_catch didn't_notice 比起 别的选择 刚好错过 没看清楚 不是为了 未见过 没跟上"),
        (.alternate,"或是 或者 还是 而是 而非 其他 另一 别的 不同 替代 比较 候选 选择 取舍 other another alternatives candidate candidates different options possibilities rather_than instead_of prefer_to over"),
    ]

    private struct Node {
        var edges=[String:Int]()
        var marked=[Cue]()
    }
    private static let dictionary:[Node] = {
        var trie=[Node()]
        for (label,line) in terms {
            for item in line.split(separator:" ") {
                let word=String(item)
                let path=word.utf8.first!<128 ? word.split(separator:"_").map(String.init):word.unicodeScalars.map(String.init)
                var at=0
                for name in path {
                    if let found=trie[at].edges[name] {at=found}
                    else {
                        let tail=trie.count
                        trie[at].edges[name]=tail
                        trie.append(Node())
                        at=tail
                    }
                }
                if !trie[at].marked.contains(label){trie[at].marked.append(label)}
            }
        }
        return trie
    }()

    struct Input {
        let en:Bool
        let eligible:[Intent]
        let domain:Set<Event>
        let ids:[Int]
        let reason:String
        func supported(_ answer:Intent,_ context:Context)->Bool {
            if answer == .explain {return context.ratingCount>0}
            guard let e=context.last,domain.contains(e) else{return false}
            switch answer {
            case .recall,.progress:return true
            case .why:return e == .duet && context.hasRationale
            case .plan:return context.hasPlan
            case .explain:return false
            }
        }
    }

    static let dimension=1408
    static let semanticWidth=128
    static func strength(_ id:Int)->Float {
        switch id {
        case 0..<96:return 1
        case 96..<128:return 0.75
        case 128..<384:return 0.26
        default:return 0.13
        }
    }

    private struct Passage {
        var en=false
        var tokens=[String]()
        var mixed=false
        var quoted=false
        var punctuation=false
        var queryMarks=0
        var boundaries=0
        var form:String=""
        init(_ input:String) {
            var folded=input.precomposedStringWithCompatibilityMapping.lowercased().replacingOccurrences(of:"’",with:"'").trimmingCharacters(in:.whitespaces)
            for name in ["星芽","小星芽","xingya,","xingya ","xing ya,","hey xingya,","嗨星芽","小芽"] where folded.hasPrefix(name) {
                folded.removeFirst(name.count)
                folded=folded.trimmingCharacters(in:CharacterSet(charactersIn:" ,!"))
                break
            }
            // In yes/no compounds the shared negative morpheme is an
            // interrogative marker, not a negation of the whole question.
            for (part,question) in [("是不是","是否"),("能不能","能否"),("有没有","有无"),("可不可以","可否"),("而不是","而非")] where folded.contains(part) {
                folded=folded.replacingOccurrences(of:part,with:question)
            }
            var han=false,latin=false,word=""
            var index=0
            for c in folded.unicodeScalars {
                let n=c.value
                if (97...122).contains(n) || n==39 && !word.isEmpty {
                    word.unicodeScalars.append(c)
                    latin=true
                    continue
                }
                if !word.isEmpty { tokens.append(word);word="" }
                if (0x3400...0x9fff).contains(n) {
                    han=true
                    tokens.append(String(c))
                } else if c=="?" {
                    queryMarks+=1
                    index=tokens.count
                } else if c=="," || c=="。" || c=="." || c=="!" {
                    if !tokens.isEmpty && tokens.last != "|" { tokens.append("|");boundaries+=1 }
                } else if c==" " || c=="-" || c=="…" || c=="—" || c=="~" || c=="、" {
                    continue
                } else if c=="\"" || c=="“" || c=="”" || c=="「" || c=="」" || c=="『" || c=="』" || c=="‘" || n==39 {
                    quoted=true
                } else if (48...57).contains(n) {tokens.append(String(c))}
                else {punctuation=true}
            }
            if !word.isEmpty {tokens.append(word)}
            if tokens.last=="|" {tokens.removeLast();boundaries-=1}
            en = !han
            mixed=han && latin
            if index>0 && index<tokens.count {punctuation=true}
            form=en ? " "+tokens.filter{$0 != "|"}.joined(separator:" ")+" ":tokens.joined()
        }
    }

    private struct Scan {
        let p:Passage
        var flags=Set<Cue>()
        var spans=[(Int,Cue)]()
        var covered=0
        var total=0
        init(_ text:String) {
            p=Passage(text)
            let t=p.tokens
            var last=0
            for start in t.indices where t[start] != "|" {
                total+=1
                var at=0
                for j in start..<t.count {
                    guard let dest=dictionary[at].edges[t[j]] else{break}
                    at=dest
                    if dictionary[at].marked.isEmpty{continue}
                    covered+=max(0,j+1-max(start,last))
                    last=max(last,j+1)
                    for cue in dictionary[at].marked {
                        if flags.insert(cue).inserted {spans.append((start,cue))}
                    }
                }
            }
        }
        func has(_ a:Cue...)->Bool { !flags.isDisjoint(with:a) }
        func contains(_ options:[String])->Bool { options.contains{p.form.contains($0)} }
        func starts(_ options:[String])->Bool { options.contains{p.form.hasPrefix($0)} }
        func ends(_ options:[String])->Bool { options.contains{p.form.hasSuffix($0)} }
        var domain:Set<Event> {
            var result=Set(Event.allCases)
            if has(.art,.original) {result.formIntersection([.duet,.path])}
            if has(.route) && !has(.wind) {result.formIntersection([.duet,.path])}
            if has(.wind){result.formIntersection([.star,.inertia])}
            if has(.inertia){result.formIntersection([.inertia])}
            if has(.reaching) && !has(.art,.wind,.original) {result.formIntersection([.reach])}
            return result
        }
        var interaction:[Bool] {
            let p=self.p
            let past=has(.past,.recent)
            let task=has(.practice,.trial,.event,.art,.reaching,.wind,.body,.route)
            let curiosity=has(.what,.how,.why,.ask,.remember) || p.queryMarks>0
            let me=has(.speaker,.userStyle,.rated)
            let compare=has(.change,.comparison)
            let judge=has(.quality,.pass,.result,.measure,.gained)
            let style=has(.taste,.fondness,.alignment,.userStyle)
            let motivation=has(.reason,.why,.decision)
            let future=has(.intention,.later,.prospect,.futureActor)
            let length=total
            return [
                p.en, p.queryMarks>0, p.boundaries>0, p.quoted,p.mixed,p.punctuation,
                length>9,length>18,covered*2<total,curiosity,
                past && task, has(.doing,.sequence,.detail) && past,
                past && has(.practice,.event,.trial),
                has(.ask,.what,.remember) && task,
                task && judge,compare && judge, past && judge, has(.measure) && past,
                has(.how,.yesno) && judge,motivation && has(.art,.select,.compose,.shape),
                has(.why) && has(.now,.recent,.past),
                has(.select) && has(.why,.how,.what,.reason),
                me && style, me && has(.approval,.rated) && has(.style,.art),
                me && style && has(.what,.ask,.style,.how),
                has(.rated,.approval) && style,
                future && has(.desire,.attempt),future && has(.what,.how,.ask),
                has(.futureActor) && has(.desire,.intention,.focus),
                has(.selfActor) && has(.later,.prospect),
                has(.judgment,.compliment) && !curiosity,
                has(.userAct,.other,.mutate,.imperative,.counterfactual,.quotation)
            ]
        }
        func encode()->[Int] {
            var output=Set<Int>()
            for a in flags {output.insert(a.rawValue)}
            for (j,active) in interaction.enumerated() where active {output.insert(96+j)}
            var prev=93
            for (_,tag) in spans {
                let next=tag.rawValue
                output.insert(128+((prev*131+next*11)%256))
                prev=next
            }
            // Character fragments in Mandarin, word fragments in English.
            for start in p.tokens.indices where p.tokens[start] != "|" {
                var h:UInt32=2166136261
                for j in start..<min(start+(p.en ? 2:3),p.tokens.count) {
                    if p.tokens[j]=="|"{break}
                    for b in p.tokens[j].utf8 {h=(h ^ UInt32(b)) &* 16777619}
                    h=(h ^ 255) &* 16777619
                    let key=(h ^ (h>>16)) & 1023
                    output.insert(384+Int(key))
                }
            }
            return output.sorted()
        }
    }

    // Hard exclusions cover the complete utterance. Even a highly confident
    // first question never bypasses a later action or preference request.
    private static func stop(_ s:Scan)->String? {
        let p=s.p
        if s.total<2 || s.total>180 || p.mixed || p.quoted || p.punctuation || p.queryMarks>1 || p.boundaries>4 {return "format"}
        if s.has(.mutate,.addressMachine,.imperative,.repeatAction,.andThen) {return "action"}
        if s.has(.reportSpeech,.quotation,.topicHistory,.topicSystem,.teaching,.learningMethod) {return "scope"}
        if s.has(.other,.asksUser) {return "speaker"}
        if s.has(.userAct) && !(s.has(.contrast) && s.has(.selfActor,.own) &&
            s.contains(["没看","没注意","没赶上","没留意"," i missed "," i didn't see "])) {return "speaker"}
        if !p.en && p.form.replacingOccurrences(of:"其他",with:"").contains("他") {return "speaker"}
        if !p.en && p.form.contains("她") {return "speaker"}
        if s.has(.remote,.counterfactual,.unrelated,.generic) {return "topic"}
        if s.has(.correction,.ability) {return "unsupported"}
        if s.has(.judgment){return "rating"}
        if p.en {
            if s.starts([" do "]) && !s.starts([" do you "," do i "," do we "]) {return "imperative"}
            if s.contains([" then "," afterwards "," and afterward "," and later "," and now "," as well as "]) && s.has(.direct,.attempt,.doing) {return "multiple"}
            if s.contains([" there is "," i was practicing "," i have been practicing "," i once "," i am practicing "," about their "," my performance "," my turn "," my fingers "," my attempt "," i moved "]) {return "speaker"}
            if s.starts([" change "," remember "," arrange "," start "," your "]) {return "unsupported"}
            if s.starts([" what does "]) && !s.has(.taste,.rated,.approval) {return "unsupported"}
            if s.contains([" memory "," algorithm "," engineering "," actor "," third person "," someone else "," computing "," database "," why did i "," i was doing "," my previous "," music "," singing "," assignment "," homework "," result of my "," in class "," forecast "," concert "]) && !s.contains(["refresh my memory "]) {return "offtopic"}
        }else{
            if s.contains(["我在练","看见我","看到我","关于我自己","我今天","我练的","我刚才","我当时","我跑","我这边","我拿手","我的左手","我的右手","我用手","我本人","我在这","我刚做","我自己练","我刚演","我自己跳","我上次练"]) && !s.has(.approval) {return "speaker"}
            if s.contains(["我喜欢你","你喜欢","怎么学","我刚才做"] ) && !s.has(.what,.ask,.style,.rated) {return "unsupported"}
            if s.contains(["请把","再做一","再练一","练练看","来一次","来一遍","现在去","现在把","动一下","动一动","给我动","请继续","再演","请重复","准备好了吗","想做什么就","想练什么都","什么都行","都行呀","后再","开始练","赶快","你能把手","现在跳","快点","接着跳","接着练刚","我要你","给我示范","现在请","这就去","动吧","举个手","答完","接下来请","我还想问","开始下一","现在练习","按这个","说完后","帮我把","动作吧","去试试","接着练吧","并再","听我的"]) {return "request"}
            if s.contains(["怎么学到","怎么学习","如何学习","你会从","怎么记得","可以接着练","怎么才会","能给我跳","替我选","能不能继续","能否继续"]) {return "unsupported"}
            if s.has(.later) && s.has(.past,.recent) && s.contains(["和下一","还有下一","和你下","以及你下","和接下","还有接下"]) {return "multiple"}
            if s.has(.why) && (s.has(.taste,.userStyle) || s.contains(["跳得好吗","做得好吗","练得好","有进步","练得怎么样","表现好吗"])) {return "multiple"}
        }
        if p.en {
            if s.has(.direct) {
                // Distinguish a causal past-tense question from an imperative.
                let pastQuestion=s.contains(["why did you do ","how did you do ","what made you do ","what did you do ","why did you ","what was ","why was "])
                if !pastQuestion || s.has(.andThen) || p.boundaries>1 {return "imperative"}
            }
            if s.has(.negation) {
                if !s.has(.contrast) || s.contains([" don't "," do not "," never "," cannot "," won't "," stop "," not asking "]) {return "negative"}
            }
            if s.starts([" dance "," start "," perform "," move "," choose "," make "," try "," rehearse "," act "," do it "," do that "," do the "," watch "," practice "," pick "," stand "," continue "," go "," you "," i want you "," i would like you "," i like "," i love "," i prefer "]) {return "statement"}
            if s.contains([" let me see "," you could "," can you try "," can you choose "," can you practice "," please dance "," i'd like to see "," i want to see "," please perform "," now do "," now try "," please do "," please make "," then try "," then perform "," then practice "," then show "," like you to "," now repeat "," after you "," perform a "," give us "," get started "," and do "," and now "," and can you "," and could you "," and would you "]) {return "request"}
            if s.contains([" how to "," should i "," should we "," how do i "," why do people "," how do people "," can people "," how does a "," what is your favourite "," what can i "," who "," what time "," should you "," do you feel bored "," do you know how "," any advice "," a guide "," what is practice "," what are you doing "," are you busy "," are you working "," do you usually "," do you normally "]){return "offtopic"}
            if s.contains([" and why "," and what "," and how "," and which "," and where "," or why "]) && !s.has(.sequence) {
                if !s.has(.quality,.change,.measure) || s.has(.later,.why,.taste){return "multiple"}
            }
            if s.contains([" i like "," i love "," i prefer "]) && !s.has(.what,.how,.ask,.remember,.rated){return "opinion"}
            if s.has(.compliment) && !s.has(.what,.why,.ask,.rated) {return "opinion"}
        }else{
            if (s.has(.direct) && !s.contains(["认为我","以为我"])) || s.contains(["再去","再把","再做一次","再来一","再练一","再跳一","再试一下","接着做","接着跳","接着练吧","照着","回答以后","之后你就","跟我做","跟着做","你表演给","马上跳","现在开始","跳给","练给","快跳","去试一下","帮忙","把手放","再给","就跳","就做","就练","继续刚才","给我编","做一下","给我跳","给我选","给我看看","换一段","演一遍","按我说","改一个","请你练","动起来"]) {return "request"}
            if s.ends(["动吧","试吧","练吧","跳吧","走吧","做吧","试试吧","练练","给我看","给我瞧","就做","试试看","重来","开始吧","再试试","去试","一下吧"]) {return "imperative"}
            if s.has(.negation) || s.contains(["别再","别练","别做","别说","别问","别给","别谈","别管","别提","别告诉","别记","别试","别跳","请勿","没有进步","不太喜欢","没进步","不能","没成功","并没有","并没"]) {return "negative"}
            if s.contains(["我喜欢这","我爱这","我喜欢那","挺好","非常好","真不错","我给你一","不喜欢","不太喜欢","我很喜欢","这支舞我喜欢","这段舞我喜欢","我很满意","给你满","给你奖励","得真好","得太好","你比刚才还","你比上次还","我觉得你","你做得真","好极了","了不起"]) {return "opinion"}
            if s.has(.compliment) && !s.has(.what,.why,.ask,.rated,.how,.yesno) && p.queryMarks==0{return "opinion"}
            if !s.has(.change) && s.ends(["好呢","好多呢","棒呢","准呢","快呢","稳呢","多了","好呀","真棒","真稳","喜欢呢","喜欢呀"]) && !s.has(.what,.how,.why) && p.queryMarks==0{return "opinion"}
            if s.contains(["你平时怎么","一般怎么","你会哪些","你能做什么","你的爱好","你会什么","能表演","如何才","你怎么才能","你现在在做","你正在做","我来做","能不能帮","你知道什么是","你喜欢什么","问你怎么学","你会给我","为什么能","怎么能","你有什么本事","我下一步","我下次","能做到什么","教我","我想跟你学"]) {return "offtopic"}
            if s.has(.later) && s.has(.why) && s.has(.futureActor) {return "multiple"}
            if s.has(.later) && s.has(.approval,.taste) && s.has(.what,.how) && s.has(.futureActor) && !s.has(.focus,.desire) {return "multiple"}
        }
        // A few coincidental cues embedded in a different topic are weak
        // grounds for using a person's local practice history.
        if s.total>=8 && s.covered*10 < s.total*3 {return "sparse"}
        return nil
    }

    private static func permissible(_ s:Scan)->[Intent] {
        let p=s.p
        let directQuestion=s.has(.what,.how,.why,.ask,.remember) || p.queryMarks>0 ||
            (!p.en && s.ends(["没","没有","了么","是否","没呀","没啊","呢"]))
        let zhSoft=s.has(.yesno) && !s.has(.compliment,.judgment)
        let enSoft=s.has(.yesno) && (s.starts([" what "," when "," how "," why "," did "," are "," do "," was "," is "," any "," has "," have "," which "," can "," could "," would "," will "," were "]) || s.has(.conversational))
        guard directQuestion || (p.en ? enSoft:zhSoft) else{return []}
        let dance=s.has(.art,.original,.style,.event,.shape,.body,.route)
        let task=dance || s.has(.practice,.trial,.wind,.inertia,.reaching)
        let time=s.has(.recent,.past,.trial)
        let noted=s.has(.now,.recent,.past,.remember,.comparison)
        let performance=s.has(.quality,.measure,.change,.pass,.result,.gained)
        let reason=s.has(.why,.reason,.decision) || s.has(.select,.compose) && s.has(.how)
        let personal=s.has(.speaker,.userStyle,.alignment,.group) && s.has(.taste,.fondness,.alignment,.rated,.approval)
        let future=s.has(.later,.intention,.prospect,.futureActor) || s.has(.desire) && s.has(.attempt,.focus,.practice)
        let perspective=s.has(.selfActor,.own)
        let selection=s.has(.select,.compose,.shape,.decision,.art,.event)
        let movement=s.has(.event,.practice,.art,.body,.route,.wind,.inertia,.reaching,.original)
        let subject=s.has(.recent,.now,.shape,.body,.original,.art,.event,.practice,.route)
        let compact=s.total<=(p.en ? 7:9)
        var choices=[Intent]()
        if !s.has(.why) && (!s.has(.later) || !s.has(.futureActor,.desire)) {
            if (time || s.has(.remember,.practice)) && (task || s.has(.doing,.practice,.remember)) &&
                s.has(.what,.ask,.remember,.detail,.sequence,.how) {choices.append(.recall)}
            if (performance && (task || noted || s.has(.change,.gained,.pass))) ||
                (time && s.has(.how) && task) {choices.append(.progress)}
        }
        if subject && reason && (selection || noted && s.has(.doing)) && !s.has(.wind,.reaching,.inertia) {
            if s.has(.why,.decision,.select,.reason,.compose){choices.append(.why)}
        }
        if personal && (movement || !s.has(.gained)) && (s.has(.art,.body,.event,.original,.shape,.taste) || s.has(.style) && s.has(.userStyle,.approval)) && !s.has(.wind,.inertia,.reaching) &&
            s.has(.what,.ask,.how,.remember,.yesno) {
            if !s.has(.why) && (!s.has(.judgment) || s.has(.rated)) {choices.append(.explain)}
        }
        if future && (movement || s.has(.later,.futureActor,.attempt) || compact && perspective) &&
            (s.has(.desire,.focus,.intention,.attempt,.futureActor) || s.has(.later) && task) &&
            !s.has(.why) && (task || perspective || s.has(.intention,.futureActor,.later)) {
            choices.append(.plan)
        }
        return choices
    }

    static func extract(_ text:String,diagnostic:Bool=false)->Input? {
        guard !text.isEmpty,text.utf8.count<=720 else{return nil}
        let scan=Scan(text),cause=stop(scan)
        let choices=cause==nil ? permissible(scan):[]
        if !diagnostic && choices.isEmpty{return nil}
        return Input(en:scan.p.en,eligible:choices,domain:scan.domain,ids:scan.encode(),
                     reason:cause ?? (choices.isEmpty ? "evidence":"ok"))
    }

    #if !ROBUST_EXPORT
    struct Projection {
        let width:Int,units:Int,classes:Int
        let x:[Float],h:[Float],z:[Float],b:[Float]
        private static func unpack(_ s:String,_ scale:Float)->[Float] {
            guard scale.isFinite,let data=Data(base64Encoded:s) else{return []}
            return data.map{Float(Int8(bitPattern:$0))*scale}
        }
        init(_ width:Int,_ units:Int,_ input:String,_ sx:Float,_ hidden:[Float],
             _ output:String,_ so:Float,_ bias:[Float]) {
            self.width=width;self.units=units;classes=bias.count
            self.x=Self.unpack(input,sx);self.h=hidden
            self.z=Self.unpack(output,so);self.b=bias
        }
        func posterior(_ item:Input)->[Float] {
            let n=classes,u=units
            guard n>0,u>=0,width>0, x.count==width*u, h.count==u,
                  z.count==n*(u>0 ? u:width) else{return []}
            var result=b
            if u>0 {
                var v=h
                for slot in item.ids where slot<width {
                    let f=RecallRobust.strength(slot)
                    for j in 0..<u {v[j]+=f*x[slot*u+j]}
                }
                for j in 0..<u where v[j]>0 {
                    for k in 0..<n {result[k]+=v[j]*z[j*n+k]}
                }
            }else{
                for slot in item.ids where slot<width {
                    let f=RecallRobust.strength(slot)
                    for k in 0..<n {result[k]+=f*z[slot*n+k]}
                }
            }
            guard let maximum=result.max(),maximum.isFinite else{return []}
            var sum:Float=0
            for i in result.indices {
                result[i]=exp(result[i]-maximum)
                sum+=result[i]
            }
            if !sum.isFinite || sum<=0{return []}
            return result.map{$0/sum}
        }
    }

    struct Vote {
        let intent:Intent?
        let score:Float
        let inquiry:Float
        let primary:[Float]
        let topic:[Float]
        func accepted(_ x:Input,_ context:Context)->Intent? {
            guard let a=intent,x.eligible.contains(a),x.supported(a,context),
                  score>=RecallRobustWeights.minimum,inquiry>=RecallRobustWeights.support else{return nil}
            return a
        }
    }
    static func vote(_ x:Input)->Vote? {
        let a=RecallRobustWeights.primary.posterior(x)
        let b=RecallRobustWeights.readOnly.posterior(x)
        let c=RecallRobustWeights.topic.posterior(x)
        let linear=RecallRobustWeights.linear.posterior(x)
        guard a.count==6,b.count==2,c.count==5,linear.count==6 else{return nil}
        let alpha=RecallRobustWeights.alpha
        var weighted=[alpha*a[0]+(1-alpha)*b[0]]
        for i in 0..<5 {
            weighted.append(alpha*a[i+1]+(1-alpha)*b[1]*c[i])
        }
        let gamma=RecallRobustWeights.gamma
        for i in weighted.indices {weighted[i]=(1-gamma)*weighted[i]+gamma*linear[i]}
        guard let best=weighted.max(),best.isFinite,
              let i=weighted.firstIndex(of:best) else{return nil}
        return Vote(intent:i>0 ? Intent.allCases[i-1]:nil,score:best,inquiry:b[1],primary:a,topic:c)
    }
    /// Optional one-time off-main-thread preparation. No text or user data.
    static func prepare() {
        _=dictionary.count
        _=RecallRobustWeights.primary.x.count
        _=RecallRobustWeights.readOnly.x.count
        _=RecallRobustWeights.topic.x.count
        _=RecallRobustWeights.linear.z.count
    }

    static func suggest(_ text:String,context:Context)->Intent? {
        guard let x=extract(text),let v=vote(x) else{return nil}
        return v.accepted(x,context)
    }
    #endif
}
