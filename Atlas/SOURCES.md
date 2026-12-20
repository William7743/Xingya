# 成人解剖骨与关节关系图谱

核对日期：2026-12-19（UTC）。生成器为 Python 3.11 标准库程序；无需网络、第三方包或应用。运行 `python3 work/Live/Atlas/build_atlas.py`，所有生成文件固定写入本目录。资料中的事实经重新整理成结构化数据，未复制图像、网格或长篇原文。

## 文件与统计

| 文件 | 内容 |
|---|---|
| `build_atlas.py` | 可复现生成器，含中文口径及完整性断言 |
| `bones.json` | 206块标准成人骨，不含牙、肋软骨及额外籽骨 |
| `teeth.json` | 32颗完整恒牙，含第三磨牙，使用FDI编号 |
| `joints.json` | 442条关系：410条骨间结构关系、32条牙槽连接 |
| `nonosseous_structures.json` | 30个非独立骨节点：24肋软骨、3胸骨部件、1寰椎横韧带、2腕关节盘 |
| `nonosseous_joints.json` | 53条涉及非独立骨节点的连接，主表不重复列入 |
| `variants.json` | 双侧II型月骨的添加规则、双侧骰舟滑膜关节的替换规则，默认不应用 |
| `joint_groups.json` | 关系ID→宽分类，如上肢连接；这是区域分类，不是每条记录中的具体`group` |
| `joint_sources.json` | 每条主表及非骨表关系的来源链接 |
| `references.json` | 来源名称→网址 |
| `validation.json` | 计数、检查结果、同对骨多结构关系清单 |

计数分为**记录数**和**解剖关节组数**，都不等于可独立旋转的自由度数。

| 范围 | 关系记录数 | 按`group`去重 |
|---|---:|---:|
| 仅206骨之间 | 410 | 352 |
| 加32颗牙槽连接（主表） | 442 | 384 |
| 非骨端点补充表 | 53 | 53 |
| 两表合并 | 495 | 432 |
| 两表合并但不含牙 | 463 | 400 |

非骨表中的寰枢正中关节后腔、左右桡腕关节盘面、左右胸锁第一肋软骨面，属于主表已经存在的5个组，因此384+53−5=432。**352是本表“仅骨间、按命名复合结构归组”的结果，不是所有人恒有352个关节的医学结论。** 没有把数目调整成350或360。

## 206骨的口径与ID

中轴80：颅骨22、听小骨6、舌骨1、脊柱26、胸廓25。附肢126：肩带4、上肢60、髋骨2、下肢60。共86对双侧骨及34块中线骨。这个标准清单采用融合后的骶骨、尾骨、髋骨，并把胸骨记为一块；不再将其组成部分增加到206中。[OpenStax骨骼分区](https://openstax.org/books/anatomy-and-physiology-2e/pages/7-1-divisions-of-the-skeletal-system)

左右以角色自身为准，`L.`/`R.`前缀；脊椎为`C1…C7`、`T1…T12`、`L1…L5`。手舟骨`scaphoid`与足舟骨`navicular`明确区分。手指和足趾分别用`hand_`/`foot_`，`proximal/middle/distal`是近、中、远节；拇指及拇趾没有中节。`hip`是整块髋骨，不是髋关节或股骨。完整标识符见`bones.json`。[上肢骨](https://openstax.org/books/anatomy-and-physiology-2e/pages/8-2-bones-of-the-upper-limb)、[下肢骨](https://openstax.org/books/anatomy-and-physiology-2e/pages/8-4-bones-of-the-lower-limb)

牙齿ID为`tooth11…18`、`tooth21…28`、`tooth31…38`、`tooth41…48`。象限1/2/3/4依次为右上、左上、左下、右下；个位从中切牙1到第三磨牙8。`socket_bone`给出牙槽所属颌骨；牙不是206块骨的一部分。牙根数不决定牙槽关节条数，每颗牙只记一次嵌合。[ISO/ANSI/ADA 3950编号规范](https://webstore.ansi.org/preview-pages/ADA/preview_ISO%2BANSI%2BADA%2BSpecification%2BNo.%2B3950-2010.pdf)、[纤维连接与嵌合](https://openstax.org/books/anatomy-and-physiology-2e/pages/9-2-fibrous-joints)

## 记录与分组规则

每条关节记录包括`id, a, b, name, kind, type, group`。`a/b`是端点标识符；主表端点只来自骨表或牙表。补充表允许非独立骨结构端点。`type`是中文结构分类；`kind`是角色显示与控制的粗分（固定、有限活动、明显活动），**并非临床活动范围或严格的synarthrosis/amphiarthrosis/diarthrosis分类转换**。微小声振动、牙周膜形变和软骨弹性不能由这个枚举完整表达。

同一骨对可有多条记录，但必须是不同命名结构，例如左右椎间关节、椎间盘和钩椎连接；肋头关节与肋横突关节；桡尺近侧、远侧关节与骨间膜；膝内外侧胫股面；距跟后关节与距跟舟关节的距跟部。完整清单自动写入`validation.json`，不存在用相同结构重复充数的条目。

`group`归并标准命名的复合关节：同侧肘关节三个组成部分一组；膝内外侧胫股与髌股一组；同侧距小腿一组；一个肋头与相邻两椎接触一组；同一指序的腕掌或跗跖多骨接触一组；腕中、楔舟、距跟舟各一组；骶髂前滑膜部和后韧带部一组。左右冠状缝段归一条冠状缝，左右人字缝段归一条人字缝。其他左右独立关节保留左右组。关节面属于共同囊腔或协同复合体时，不额外增加一条“整体关节”记录。[滑膜关节、关节盘及复合结构](https://openstax.org/books/anatomy-and-physiology-2e/pages/9-4-synovial-joints)

这里记录骨间连接关系，并非逐平方毫米分割每块软骨面。比如距跟舟关节的前、中距跟面合为同一骨对关系，胫距的胫骨下端及内踝面也在同一关系内；连续的同名颅缝可整体表示。齿突对寰椎前弓与对横韧带的两个滑膜面因端点性质不同明确分开。这个规则可以继续细分，但细分不能被宣传为新增独立关节。

## 重点核对

- **颅骨**：包含鼻腔及眼眶小骨连接，而不止冠状、矢状、人字、鳞状缝。各块颅骨的相邻骨数量也逐骨验证，例如额骨12、蝶骨12、筛骨13、上颌骨9；同对骨不同命名区域不重复算“相邻骨”。颞—顶分鳞状与顶乳突；颞—枕分枕乳突与岩枕；蝶—颞分蝶鳞与蝶岩。蝶枕成人融合处保留为明确标注的骨性结合遗迹，不冒充能活动的关节。[FIPAT正式解剖术语](https://fipat.library.dal.ca/wp-content/uploads/2020/09/FIPAT-TA2-Part-2.pdf)、[颅关节](https://www.kenhub.com/en/library/anatomy/the-skull-joints)、[颅缝](https://www.kenhub.com/en/library/anatomy/the-cranial-sutures)、[Elsevier蝶骨邻接](https://www.elsevier.com/resources/anatomy/skeletal-system/axial-skeleton/sphenoid-bone/16931)
- **鼻腔与腭**：保留筛—鼻、筛—腭、泪—下鼻甲、腭—下鼻甲、犁—左右上颌/腭等关系；没有把鼻中隔软骨当骨，没有加入并不直接相接的蝶骨—上颌骨关节。[鼻腔外侧壁](https://www.kenhub.com/en/library/anatomy/lateral-wall-of-the-nasal-cavity)、[鼻中隔与腭](https://www.kenhub.com/en/library/anatomy/medial-wall-of-the-nasal-cavity)、[Elsevier下鼻甲四种相邻骨](https://www.elsevier.com/resources/anatomy/skeletal-system/axial-skeleton/inferior-nasal-concha-bone/20297)
- **听小骨**：每侧锤砧、砧镫及镫骨前庭窗连接各一条；仅镫骨足板经环韧带与颞骨连接，不虚构锤骨或砧骨直接滑膜关节到颞骨。[听小骨及三种连接](https://www.kenhub.com/en/library/anatomy/auditory-ossicles)
- **脊柱**：C2/C3至L5/骶骨共23椎间盘、46左右关节突关节；C1/C2没有椎间盘。寰枕左右各一；寰枢外侧左右各一，正中关节骨面前腔在主表、横韧带后腔在补充表。[脊柱](https://openstax.org/books/anatomy-and-physiology-2e/pages/7-3-the-vertebral-column)、[寰枢关节](https://www.kenhub.com/en/library/anatomy/atlantoaxial-joint)、[腰骶三部分](https://www.kenhub.com/en/library/anatomy/lumbosacral-joint)
- **钩椎连接**：采用C2/C3至C6/C7共五对的组织学研究取样口径；其是否为真正滑膜关节有争论，故类型字段保留争议说明。教材亦有C3/C4至C6/C7四对口径；改用该口径时删除双侧C2/C3两条，骨间组数由352变350，**不能为了得到350而静默删除**。[组织学研究（Spine, 2009）](https://pubmed.ncbi.nlm.nih.gov/19455000/)、[四对教材描述](https://www.kenhub.com/en/library/anatomy/uncovertebral-joints)
- **肋椎**：第2–9肋头各接相邻两椎；1、10、11、12肋头默认单椎型。第1–10肋另有肋横突关节，11、12没有。第10肋及第9胸椎关节面存在变异，清单是明确选择的标准型，不是每个人的扫描结果。[肋椎详解](https://www.kenhub.com/en/library/anatomy/costovertebral-joints)、[Elsevier肋椎](https://www.elsevier.com/resources/anatomy/connective-tissue/connective-tissue-of-thorax/costovertebral-joints-left/21940)
- **腕与掌**：桡骨直接接手舟骨、月骨；三角骨的近侧接触通过关节盘，补充表单列，没有虚构尺骨—三角骨或尺骨—月骨直接骨关节。每侧腕间11条默认I型月骨；第2腕掌分别接大多角、小多角和头状，第4腕掌分别接头状与钩骨；没有第1—2掌骨底滑膜关节。[桡腕](https://www.kenhub.com/en/library/anatomy/the-wrist-joint)、[腕间](https://www.kenhub.com/en/library/anatomy/intercarpal-joints)、[腕掌](https://www.kenhub.com/en/library/anatomy/carpometacarpal-cmc-joints)
- **跗与跖**：保留外侧楔骨—第4跖骨的小关节面；第2跖骨接三块楔骨。距跟后关节与距跟舟关节不混为一条；骰舟默认韧带联合，具有滑膜面的个体通过替换规则表示，不能把两种型态相加。[楔骨相邻关系](https://www.kenhub.com/en/library/anatomy/cuneiform-bones)、[足关节](https://www.kenhub.com/en/library/anatomy/joints-and-ligaments-of-the-foot)、[距跟后关节](https://www.kenhub.com/en/library/anatomy/subtalar-joint)、[距跟舟](https://www.kenhub.com/en/library/anatomy/talocalcaneonavicular-joint)、[Elsevier骰舟](https://www.elsevier.com/resources/anatomy/connective-tissue/connective-tissue-of-lower-limb-left/cuboideonavicular-joint-left/22833)
- **骨间膜与骨盆**：桡尺、胫腓骨间膜作为已命名的纤维联合；骶髂前滑膜部与后骨间韧带部同属一个复合体。不是把每条韧带或肌腱都算成额外关节。[桡尺连接](https://teachmeanatomy.info/upper-limb/joints/radioulnar-joints/)、[胫腓三部分](https://www.kenhub.com/en/library/anatomy/tibiofibular-joints)、[骶髂复合体](https://www.kenhub.com/en/library/anatomy/sacroiliac-joint)

## 肋软骨、单块骨内部关系与排除范围

肋骨前端和胸骨之间不是“骨直接碰骨”。24条肋软骨结合、14条胸肋连接、8条第6–10肋软骨间连接在补充表。第1胸肋为软骨结合，第2–7为滑膜型；第9–10肋软骨间按纤维连接型，可能缺失。没有把第8–10肋软骨直接连到胸骨，11、12的软骨末端不接胸骨。胸骨柄体与剑胸连接用`bone_part`节点表示，不增加骨数。[胸廓结构](https://www.kenhub.com/en/library/anatomy/thoracic-cage)、[胸肋](https://www.kenhub.com/en/library/anatomy/sternocostal-joints)、[肋软骨间](https://www.kenhub.com/en/library/anatomy/interchondral-joints)

胸锁关节除锁骨—胸骨外，还涉及第一肋软骨上面，补充表增加这个关系并归到同侧胸锁组。[NCBI胸锁关节](https://www.ncbi.nlm.nih.gov/sites/books/NBK537258/)

舌骨靠肌肉、筋膜及韧带悬挂，没有与其他骨形成普通骨性关节，因此没有编造舌骨—下颌骨或舌骨—颈椎关节。肩胛胸壁滑动属于功能性连接，不伪称滑膜关节。喉软骨关节、所有独立韧带/腱附着、额外籽骨、缝间骨、未融合的儿童骨化中心、个体变异尾椎间连接不在此206骨图谱范围；膝/颞下颌/胸锁的关节盘与半月板作用已注明，不继续将每个盘面全部拆成独立关节。**补充表是明确范围的扩展，不宣称涵盖人体所有软组织结构。**

默认I型月骨没有月钩面，II型可每侧加1条关系但仍归现有腕中组；因此关系数量会变化，组数可以不变。骰舟变异采用替换，组数不变。[月骨型态综述](https://pmc.ncbi.nlm.nih.gov/articles/PMC9839928/)、[骰骨变异](https://www.kenhub.com/en/library/anatomy/cuboid)

## 与角色驱动的接口

`Anatomy.swift`中的`BodyMap`是皮肤变形与动作驱动节点，不是这206块骨。肩、肘、腕、膝、踝等驱动位置不增加骨数。这里的`hip`是髋骨，而BodyMap中同名节点是驱动坐标，应由主程序明确映射。`owner_bone`仅表示非独立骨节点的空间归属，用于选中与定位；**不是额外关节，不保证软组织只能刚体跟随这一块骨**。

不能将495条记录机械转换成495个互相独立的转轴。共囊复合关节应共享合适的运动学状态，颅缝保持固定，肋软骨用弹性或关联变形，舌骨使用悬挂驱动。主表不包含肋软骨路径，所以只有主表时胸骨与肩带上肢会与躯干骨图分开；把补充结构接入后，除舌骨以外全部结构连通。

## 验证范围

生成器检查206/32计数、86对左右骨、ID唯一和互斥、关节端点存在、无自连接、同名同类型无重复、双侧镜像、颅骨相邻数、23椎间盘及46关节突关节、拇指拇趾无中节、11/12肋无横突关节，以及包含非骨路径和部件归属后的图连通性。`validation.json`列出全部同骨对多结构关系，供审查。

这些是结构与口径验证，不是人体扫描、个体化诊断或运动范围测量。名称、骨关系与典型变异按上述解剖来源核对；成人骨数、关节融合程度、牙列和部分关节面仍有正常个体差异。
