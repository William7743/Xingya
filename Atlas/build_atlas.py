#!/usr/bin/env python3
"""成人标准206骨、完整恒牙与关节关系图谱。Python 3.11，仅用标准库。

运行：python3 work/Live/Atlas/build_atlas.py
输出始终写入本脚本所在目录。说明及来源见 SOURCES.md。
这是明确口径的解剖关系数据，不是“每个人恒有若干个关节”的声明。
"""
from __future__ import annotations

import json
import re
from collections import Counter, defaultdict, deque
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SIDES = (("L.", "左"), ("R.", "右"))
bones: list[dict] = []
teeth: list[dict] = []
joints: list[dict] = []
nonosseous_structures: list[dict] = []
nonosseous_joints: list[dict] = []
variants: list[dict] = []
groups: dict[str, str] = {}

REFERENCES = {
    "counts": "https://openstax.org/books/anatomy-and-physiology-2e/pages/7-1-divisions-of-the-skeletal-system",
    "terminology": "https://fipat.library.dal.ca/wp-content/uploads/2020/09/FIPAT-TA2-Part-2.pdf",
    "skull": "https://www.kenhub.com/en/library/anatomy/the-skull-joints",
    "sutures": "https://www.kenhub.com/en/library/anatomy/the-cranial-sutures",
    "sphenoid": "https://www.elsevier.com/resources/anatomy/skeletal-system/axial-skeleton/sphenoid-bone/16931",
    "nasal": "https://www.kenhub.com/en/library/anatomy/lateral-wall-of-the-nasal-cavity",
    "septum": "https://www.kenhub.com/en/library/anatomy/medial-wall-of-the-nasal-cavity",
    "concha": "https://www.elsevier.com/resources/anatomy/skeletal-system/axial-skeleton/inferior-nasal-concha-bone/20297",
    "ossicles": "https://www.kenhub.com/en/library/anatomy/auditory-ossicles",
    "atlantoaxial": "https://www.kenhub.com/en/library/anatomy/atlantoaxial-joint",
    "spine": "https://openstax.org/books/anatomy-and-physiology-2e/pages/7-3-the-vertebral-column",
    "lumbosacral": "https://www.kenhub.com/en/library/anatomy/lumbosacral-joint",
    "uncovertebral_research": "https://pubmed.ncbi.nlm.nih.gov/19455000/",
    "uncovertebral_textbook": "https://www.kenhub.com/en/library/anatomy/uncovertebral-joints",
    "ribs": "https://www.kenhub.com/en/library/anatomy/costovertebral-joints",
    "ribs_elsevier": "https://www.elsevier.com/resources/anatomy/connective-tissue/connective-tissue-of-thorax/costovertebral-joints-left/21940",
    "thorax": "https://www.kenhub.com/en/library/anatomy/thoracic-cage",
    "sternocostal": "https://www.kenhub.com/en/library/anatomy/sternocostal-joints",
    "interchondral": "https://www.kenhub.com/en/library/anatomy/interchondral-joints",
    "sternoclavicular": "https://www.ncbi.nlm.nih.gov/sites/books/NBK537258/",
    "upper": "https://openstax.org/books/anatomy-and-physiology-2e/pages/8-2-bones-of-the-upper-limb",
    "synovial": "https://openstax.org/books/anatomy-and-physiology-2e/pages/9-4-synovial-joints",
    "radioulnar": "https://teachmeanatomy.info/upper-limb/joints/radioulnar-joints/",
    "wrist": "https://www.kenhub.com/en/library/anatomy/the-wrist-joint",
    "carpal": "https://www.kenhub.com/en/library/anatomy/intercarpal-joints",
    "cmc": "https://www.kenhub.com/en/library/anatomy/carpometacarpal-cmc-joints",
    "sacroiliac": "https://www.kenhub.com/en/library/anatomy/sacroiliac-joint",
    "lower": "https://openstax.org/books/anatomy-and-physiology-2e/pages/8-4-bones-of-the-lower-limb",
    "tibiofibular": "https://www.kenhub.com/en/library/anatomy/tibiofibular-joints",
    "foot": "https://www.kenhub.com/en/library/anatomy/joints-and-ligaments-of-the-foot",
    "subtalar": "https://www.kenhub.com/en/library/anatomy/subtalar-joint",
    "tcn": "https://www.kenhub.com/en/library/anatomy/talocalcaneonavicular-joint",
    "cuneiform": "https://www.kenhub.com/en/library/anatomy/cuneiform-bones",
    "cubonavicular": "https://www.elsevier.com/resources/anatomy/connective-tissue/connective-tissue-of-lower-limb-left/cuboideonavicular-joint-left/22833",
    "lunate_variation": "https://pmc.ncbi.nlm.nih.gov/articles/PMC9839928/",
    "cuboid_variation": "https://www.kenhub.com/en/library/anatomy/cuboid",
    "teeth": "https://webstore.ansi.org/preview-pages/ADA/preview_ISO%2BANSI%2BADA%2BSpecification%2BNo.%2B3950-2010.pdf",
    "fibrous": "https://openstax.org/books/anatomy-and-physiology-2e/pages/9-2-fibrous-joints",
}


def joint_sources(row: dict) -> list[str]:
    """每条关系指向可核对的来源，宽分类仅用于缺省来源选择。"""
    category = groups[row["id"]]
    source_keys = {
        "颅缝与颅底连接": ["skull", "sutures", "terminology", "sphenoid", "nasal", "septum", "concha"],
        "颞下颌": ["skull", "synovial"], "听小骨连接": ["ossicles"],
        "脊柱连接": ["spine", "atlantoaxial", "lumbosacral"],
        "钩椎连接": ["uncovertebral_research", "uncovertebral_textbook"],
        "肋椎连接": ["ribs", "ribs_elsevier"],
        "上肢连接": ["upper", "synovial"], "骨盆连接": ["sacroiliac"],
        "下肢连接": ["lower", "synovial", "foot"],
        "牙槽连接": ["teeth", "fibrous"],
        "胸廓非骨端点连接": ["thorax", "sternocostal", "interchondral"],
        "单块骨内部连接": ["thorax", "terminology"],
        "非骨关节面": ["atlantoaxial", "wrist", "sternoclavicular"],
    }[category]
    key = row["id"][2:] if row["id"].startswith(("L.","R.")) else row["id"]
    if key.startswith("sternoclavicular"):
        source_keys = ["sternoclavicular"]
    elif "radioulnar" in key:
        source_keys = ["radioulnar", "fibrous"]
    elif key.startswith(("radioscaphoid", "radiolunate", "disc_triquetral")):
        source_keys = ["wrist"]
    elif key.startswith("carpal."):
        source_keys = ["carpal"]
    elif key.startswith("cmc"):
        source_keys = ["cmc"]
    elif "tibiofibular" in key:
        source_keys = ["tibiofibular"]
    elif key.startswith("subtalar"):
        source_keys = ["subtalar"]
    elif key in {"talocalcaneonavicular.talocalcaneal", "talonavicular"}:
        source_keys = ["tcn"]
    elif key.startswith(("cuneonavicular", "intercuneiform", "cuneocuboid", "tmt")):
        source_keys = ["cuneiform", "foot"]
    elif key == "cuboideonavicular":
        source_keys = ["cubonavicular", "cuboid_variation"]
    return [REFERENCES[k] for k in source_keys]


def bone(ident: str, name: str, region: str) -> None:
    bones.append(dict(id=ident, name=name, region=region))


def joint(ident: str, a: str, b: str, name: str, kind: str,
          typ: str, group: str, target: list | None = None) -> None:
    row = dict(id=ident, a=a, b=b, name=name, kind=kind, type=typ,
               group=anatomical_group(ident, name))
    (joints if target is None else target).append(row)
    groups[ident] = group


def anatomical_group(ident: str, name: str) -> str:
    """解剖学复合关节组；不是自由度，也不是仿真约束数量。"""
    side = "左" if ident.startswith("L.") else "右" if ident.startswith("R.") else ""
    key = ident[2:] if side else ident
    if key in {"coronal", "lambdoid"}:
        return {"coronal": "冠状缝", "lambdoid": "人字缝"}[key]
    if key.startswith("costovertebral"):
        return side+"第"+re.search(r"costovertebral(\d+)", key).group(1)+"肋头关节"
    if key in {"humeroulnar", "humeroradial", "proximal_radioulnar"}:
        return side+"肘关节"
    if key in {"radioscaphoid", "radiolunate", "disc_triquetral"}:
        return side+"桡腕关节"
    if key in {"carpal.scaphoid.trapezium", "carpal.scaphoid.trapezoid",
               "carpal.scaphoid.capitate", "carpal.lunate.capitate",
               "carpal.triquetrum.hamate", "carpal.lunate.hamate"}:
        return side+"腕中关节"
    if re.match(r"cmc\d", key):
        return side+"第"+re.search(r"cmc(\d)", key).group(1)+"腕掌关节"
    if key.startswith("sacroiliac."):
        return side+"骶髂关节复合体"
    if key.startswith("tibiofemoral.") or key == "patellofemoral":
        return side+"膝关节"
    if key in {"tibiotalar", "fibulotalar"}:
        return side+"距小腿关节"
    if key in {"talocalcaneonavicular.talocalcaneal", "talonavicular"}:
        return side+"距跟舟关节"
    if key.startswith("cuneonavicular."):
        return side+"楔舟关节"
    if key == "cuboideonavicular":
        return side+"骰舟连接"
    if re.match(r"tmt\d", key):
        return side+"第"+re.search(r"tmt(\d)", key).group(1)+"跗跖关节"
    if key.startswith("median_atlantoaxial."):
        return "寰枢正中关节"
    if key.startswith("sternoclavicular"):
        return side+"胸锁关节"
    return name.split("（")[0]


def build_bones() -> None:
    # 中轴80 = 颅22 + 听小骨6 + 舌骨1 + 脊柱26 + 胸廓25。
    for ident, name in [("frontal", "额骨"), ("occipital", "枕骨"),
                        ("sphenoid", "蝶骨"), ("ethmoid", "筛骨"),
                        ("vomer", "犁骨"), ("mandible", "下颌骨")]:
        bone(ident, name, "颅骨")
    skull = [("parietal", "顶骨"), ("temporal", "颞骨"),
             ("maxilla", "上颌骨"), ("zygomatic", "颧骨"),
             ("nasal", "鼻骨"), ("lacrimal", "泪骨"),
             ("palatine", "腭骨"), ("inferior_nasal_concha", "下鼻甲")]
    for p, zh in SIDES:
        for ident, name in skull:
            bone(p + ident, zh + name, "颅骨")
        for ident, name in [("malleus", "锤骨"), ("incus", "砧骨"), ("stapes", "镫骨")]:
            bone(p + ident, zh + name, "听小骨")
    bone("hyoid", "舌骨", "颈部")
    for letter, n, name in [("C", 7, "颈椎"), ("T", 12, "胸椎"), ("L", 5, "腰椎")]:
        for i in range(1, n + 1):
            suffix = "（寰椎）" if letter == "C" and i == 1 else "（枢椎）" if letter == "C" and i == 2 else ""
            bone(f"{letter}{i}", f"第{i}{name}{suffix}", "脊柱")
    bone("sacrum", "骶骨", "脊柱")
    bone("coccyx", "尾骨", "脊柱")
    bone("sternum", "胸骨", "胸廓")
    for p, zh in SIDES:
        for i in range(1, 13):
            bone(f"{p}rib{i}", f"{zh}第{i}肋骨", "胸廓")
    # 附肢126 = 肩带4 + 上肢60 + 髋骨2 + 下肢60。
    carpals = [("scaphoid", "手舟骨"), ("lunate", "月骨"),
               ("triquetrum", "三角骨"), ("pisiform", "豌豆骨"),
               ("trapezium", "大多角骨"), ("trapezoid", "小多角骨"),
               ("capitate", "头状骨"), ("hamate", "钩骨")]
    tarsals = [("talus", "距骨"), ("calcaneus", "跟骨"),
               ("navicular", "足舟骨"), ("cuboid", "骰骨"),
               ("medial_cuneiform", "内侧楔骨"),
               ("intermediate_cuneiform", "中间楔骨"),
               ("lateral_cuneiform", "外侧楔骨")]
    for p, zh in SIDES:
        for ident, name in [("clavicle", "锁骨"), ("scapula", "肩胛骨")]:
            bone(p + ident, zh + name, "肩带")
        for ident, name in [("humerus", "肱骨"), ("radius", "桡骨"), ("ulna", "尺骨")] + carpals:
            bone(p + ident, zh + name, "上肢")
        bone(p + "hip", zh + "髋骨", "骨盆")
        for ident, name in [("femur", "股骨"), ("patella", "髌骨"),
                            ("tibia", "胫骨"), ("fibula", "腓骨")] + tarsals:
            bone(p + ident, zh + name, "下肢")
        for part, met, chinese, digit, region in [
            ("hand", "metacarpal", "掌骨", "指", "上肢"),
            ("foot", "metatarsal", "跖骨", "趾", "下肢")]:
            for i in range(1, 6):
                bone(f"{p}{met}{i}", f"{zh}第{i}{chinese}", region)
                for seg, segname in [("proximal", "近节"), ("middle", "中节"), ("distal", "远节")]:
                    if i == 1 and seg == "middle":
                        continue
                    bone(f"{p}{part}_{seg}{i}", f"{zh}第{i}{digit}{segname}{digit}骨", region)


def build_skull() -> None:
    def s(ident, a, b, name, typ="纤维连接：骨缝"):
        joint(ident, a, b, name, "fixed", typ, "颅缝与颅底连接")
    for ident, a, b, name in [
        ("sagittal", "L.parietal", "R.parietal", "矢状缝"),
        ("sphenofrontal", "sphenoid", "frontal", "蝶额缝"),
        ("frontoethmoidal", "frontal", "ethmoid", "额筛缝"),
        ("sphenoethmoidal", "sphenoid", "ethmoid", "蝶筛缝"),
        ("sphenovomerine", "sphenoid", "vomer", "蝶犁缝"),
        ("ethmovomerine", "ethmoid", "vomer", "筛犁连接"),
        ("internasal", "L.nasal", "R.nasal", "鼻骨间缝"),
        ("intermaxillary", "L.maxilla", "R.maxilla", "上颌骨间缝（含腭正中缝前段）"),
        ("interpalatine", "L.palatine", "R.palatine", "腭骨间缝（腭正中缝后段）")]:
        s("skull." + ident, a, b, name)
    s("skull.sphenooccipital", "sphenoid", "occipital", "蝶枕骨性结合（成年融合遗迹）", "骨性结合：原蝶枕软骨结合")
    # 同一对骨的鳞部、乳突部和岩部连接是真实不同的命名区域。
    pairs = [
        ("coronal", "frontal", "parietal", "冠状缝"),
        ("lambdoid", "occipital", "parietal", "人字缝"),
        ("sphenoparietal", "sphenoid", "parietal", "蝶顶缝"),
        ("squamous", "@parietal", "temporal", "鳞状缝"),
        ("parietomastoid", "@parietal", "temporal", "顶乳突缝"),
        ("occipitomastoid", "occipital", "temporal", "枕乳突缝"),
        ("sphenosquamosal", "sphenoid", "temporal", "蝶鳞缝"),
        ("frontomaxillary", "frontal", "maxilla", "额上颌缝"),
        ("frontonasal", "frontal", "nasal", "额鼻缝"),
        ("frontolacrimal", "frontal", "lacrimal", "额泪缝"),
        ("frontozygomatic", "frontal", "zygomatic", "额颧缝"),
        ("sphenozygomatic", "sphenoid", "zygomatic", "蝶颧缝"),
        ("sphenopalatine", "sphenoid", "palatine", "蝶腭缝"),
        ("ethmomaxillary", "ethmoid", "maxilla", "筛上颌缝"),
        ("ethmonasal", "ethmoid", "nasal", "筛鼻缝"),
        ("ethmolacrimal", "ethmoid", "lacrimal", "筛泪缝"),
        ("ethmopalatine", "ethmoid", "palatine", "筛腭缝"),
        ("ethmoconchal", "ethmoid", "inferior_nasal_concha", "筛下鼻甲缝"),
        ("temporozygomatic", "@temporal", "zygomatic", "颞颧缝"),
        ("zygomaticomaxillary", "@zygomatic", "maxilla", "颧上颌缝"),
        ("nasomaxillary", "@nasal", "maxilla", "鼻上颌缝"),
        ("lacrimomaxillary", "@lacrimal", "maxilla", "泪上颌缝"),
        ("palatomaxillary", "@palatine", "maxilla", "腭上颌缝（含腭横缝）"),
        ("conchomaxillary", "@inferior_nasal_concha", "maxilla", "下鼻甲上颌缝"),
        ("vomeromaxillary", "vomer", "maxilla", "犁上颌缝"),
        ("vomeropalatine", "vomer", "palatine", "犁腭缝"),
        ("lacrimoconchal", "@lacrimal", "inferior_nasal_concha", "泪下鼻甲缝"),
        ("palatoconchal", "@palatine", "inferior_nasal_concha", "腭下鼻甲缝")]
    for p, zh in SIDES:
        for ident, a, b, name in pairs:
            s(p + ident, p + a[1:] if a.startswith("@") else a, p + b, zh + name)
        s(p + "petrooccipital", p + "temporal", "occipital", zh + "岩枕软骨结合", "软骨连接：岩枕软骨结合（可随年龄骨化）")
        s(p + "sphenopetrosal", "sphenoid", p + "temporal", zh + "蝶岩软骨结合", "软骨连接：蝶岩软骨结合（可随年龄骨化）")
        joint(p + "temporomandibular", p + "temporal", "mandible", zh + "颞下颌关节", "movable", "滑膜关节：复合铰链及滑动（含关节盘）", "颞下颌")
        joint(p + "incudomalleolar", p + "malleus", p + "incus", zh + "锤砧关节", "limited", "滑膜关节：鞍状", "听小骨连接")
        joint(p + "incudostapedial", p + "incus", p + "stapes", zh + "砧镫关节", "limited", "滑膜关节：球窝状", "听小骨连接")
        joint(p + "stapediovestibular", p + "stapes", p + "temporal", zh + "镫骨前庭窗韧带连接", "limited", "纤维连接：镫骨环韧带联合", "听小骨连接")


def build_spine() -> None:
    # C0/C1两侧各一；C1/C2正中前部一条、侧方两条；无C1/C2椎间盘。
    for p, zh in SIDES:
        joint(p + "atlantooccipital", "occipital", "C1", zh + "寰枕关节", "movable", "滑膜关节：椭圆", "脊柱连接")
        joint(p + "lateral_atlantoaxial", "C1", "C2", zh + "寰枢外侧关节", "movable", "滑膜关节：平面", "脊柱连接")
    joint("median_atlantoaxial.anterior", "C1", "C2", "寰枢正中关节前腔（齿突—寰椎前弓）", "movable", "滑膜关节：车轴", "脊柱连接")
    seq = [f"C{i}" for i in range(2, 8)] + [f"T{i}" for i in range(1, 13)] + [f"L{i}" for i in range(1, 6)] + ["sacrum"]
    for a, b in zip(seq, seq[1:]):
        joint(f"disc.{a}.{b}", a, b, f"{a}—{b}椎体间联合（椎间盘）", "limited", "软骨连接：纤维软骨联合", "脊柱连接")
        for p, zh in SIDES:
            joint(f"{p}facet.{a}.{b}", a, b, f"{zh}{a}—{b}关节突关节", "limited", "滑膜关节：平面", "脊柱连接")
    # 含C2/3的五对研究口径；四对教材口径差异见SOURCES.md。
    for i in range(2, 7):
        for p, zh in SIDES:
            joint(f"{p}uncovertebral.C{i}.C{i+1}", f"C{i}", f"C{i+1}", f"{zh}C{i}—C{i+1}钩椎关节", "limited", "钩椎连接：椎间盘外侧裂隙（关节分类有争议）", "钩椎连接")
    joint("sacrococcygeal", "sacrum", "coccyx", "骶尾联合", "limited", "软骨连接：纤维软骨联合（可骨化）", "脊柱连接")


def build_thorax() -> None:
    for p, zh in SIDES:
        for i in range(1, 13):
            a = f"{p}rib{i}"
            joint(f"{p}costovertebral{i}.same", a, f"T{i}", f"{zh}第{i}肋头—T{i}椎体关节", "limited", "滑膜关节：平面", "肋椎连接")
            if 2 <= i <= 9:
                joint(f"{p}costovertebral{i}.above", a, f"T{i-1}", f"{zh}第{i}肋头—T{i-1}椎体关节", "limited", "滑膜关节：平面", "肋椎连接")
            if i <= 10:
                joint(f"{p}costotransverse{i}", a, f"T{i}", f"{zh}第{i}肋横突关节", "limited", "滑膜关节：平面", "肋椎连接")
            cartilage = f"{p}costal_cartilage{i}"
            nonosseous_structures.append(dict(id=cartilage, name=f"{zh}第{i}肋软骨", kind="cartilage", owner_bone=a))
            joint(f"{p}costochondral{i}", a, cartilage, f"{zh}第{i}肋软骨结合", "fixed", "软骨连接：透明软骨结合", "胸廓非骨端点连接", nonosseous_joints)
            if i <= 7:
                joint(f"{p}sternocostal{i}", cartilage, "sternum", f"{zh}第{i}胸肋关节", "fixed" if i == 1 else "limited", "软骨连接：透明软骨结合" if i == 1 else "滑膜关节：平面", "胸廓非骨端点连接", nonosseous_joints)
        for i in range(6, 10):
            joint(f"{p}interchondral{i}.{i+1}", f"{p}costal_cartilage{i}", f"{p}costal_cartilage{i+1}", f"{zh}第{i}—{i+1}肋软骨间连接", "limited", "纤维连接：韧带联合（存在变异）" if i == 9 else "滑膜关节：平面", "胸廓非骨端点连接", nonosseous_joints)
    for part, name in [("manubrium", "胸骨柄"), ("body", "胸骨体"), ("xiphoid", "剑突")]:
        nonosseous_structures.append(dict(id="sternum." + part, name=name, kind="bone_part", owner_bone="sternum"))
    joint("manubriosternal", "sternum.manubrium", "sternum.body", "胸骨柄体联合", "limited", "软骨连接：纤维软骨联合（可骨化）", "单块骨内部连接", nonosseous_joints)
    joint("xiphisternal", "sternum.body", "sternum.xiphoid", "剑胸软骨结合", "fixed", "软骨连接：透明软骨结合（成年可骨化）", "单块骨内部连接", nonosseous_joints)


def build_limbs() -> None:
    for p, zh in SIDES:
        def j(key, a, b, name, typ="滑膜关节：平面", kind="limited", group="上肢连接"):
            # 以!标记中线端点。
            joint(p + key, a[1:] if a.startswith("!") else p+a,
                  b[1:] if b.startswith("!") else p+b, zh+name, kind, typ, group)
        j("sternoclavicular", "clavicle", "!sternum", "胸锁关节", "滑膜关节：鞍状（含关节盘）", "movable")
        j("acromioclavicular", "clavicle", "scapula", "肩锁关节")
        j("glenohumeral", "scapula", "humerus", "盂肱关节", "滑膜关节：球窝", "movable")
        j("humeroulnar", "humerus", "ulna", "肱尺关节", "滑膜关节：铰链", "movable")
        j("humeroradial", "humerus", "radius", "肱桡关节", "滑膜关节：球窝状（受肘复合体限制）", "movable")
        for key, name in [("proximal_radioulnar", "近侧桡尺关节"), ("distal_radioulnar", "远侧桡尺关节")]:
            j(key, "radius", "ulna", name, "滑膜关节：车轴", "movable")
        j("middle_radioulnar", "radius", "ulna", "桡尺骨间膜联合", "纤维连接：骨间膜联合")
        j("radioscaphoid", "radius", "scaphoid", "桡腕关节桡舟部", "滑膜关节：椭圆复合体", "movable")
        j("radiolunate", "radius", "lunate", "桡腕关节桡月部", "滑膜关节：椭圆复合体", "movable")
        for a, b, name in [
            ("scaphoid", "lunate", "舟月关节"), ("lunate", "triquetrum", "月三角关节"),
            ("pisiform", "triquetrum", "豌豆三角关节"),
            ("trapezium", "trapezoid", "大小多角骨间关节"),
            ("trapezoid", "capitate", "小多角头状关节"), ("capitate", "hamate", "头钩关节"),
            ("scaphoid", "trapezium", "舟大多角关节"), ("scaphoid", "trapezoid", "舟小多角关节"),
            ("scaphoid", "capitate", "舟头关节"), ("lunate", "capitate", "月头关节"),
            ("triquetrum", "hamate", "三角钩骨关节")]:
            j(f"carpal.{a}.{b}", a, b, name)
        # 1+3+1+2+1=8个腕掌骨接触关系，不把五个CMC整体再次计数。
        for n, cs in [(1, ["trapezium"]), (2, ["trapezium", "trapezoid", "capitate"]),
                      (3, ["capitate"]), (4, ["capitate", "hamate"]), (5, ["hamate"])]:
            for c in cs:
                cname = next(x["name"][1:] for x in bones if x["id"] == p+c)
                j(f"cmc{n}.{c}", c, f"metacarpal{n}", f"第{n}腕掌关节（{cname}面）", "滑膜关节：鞍状" if n == 1 else "滑膜关节：平面", "movable" if n == 1 else "limited")
        for i in range(2, 5):
            j(f"intermetacarpal{i}.{i+1}", f"metacarpal{i}", f"metacarpal{i+1}", f"第{i}—{i+1}掌骨底间关节")
        # 下肢与骨盆；骶髂关节的前滑膜部、后韧带部为不同结构。
        j("sacroiliac.synovial", "hip", "!sacrum", "骶髂关节耳状面部", group="骨盆连接")
        j("sacroiliac.syndesmosis", "hip", "!sacrum", "骶髂后方骨间韧带联合", "纤维连接：韧带联合", group="骨盆连接")
        j("hip_joint", "hip", "femur", "髋关节", "滑膜关节：球窝", "movable", "下肢连接")
        for compartment, name in [("medial", "内侧"), ("lateral", "外侧")]:
            j("tibiofemoral." + compartment, "femur", "tibia", name+"胫股关节面（膝关节）", "滑膜关节：双髁复合体（含半月板）", "movable", "下肢连接")
        j("patellofemoral", "femur", "patella", "髌股关节（膝关节）", "滑膜关节：滑车滑动", "movable", "下肢连接")
        j("proximal_tibiofibular", "tibia", "fibula", "近侧胫腓关节", group="下肢连接")
        j("middle_tibiofibular", "tibia", "fibula", "胫腓骨间膜联合", "纤维连接：骨间膜联合", group="下肢连接")
        j("distal_tibiofibular", "tibia", "fibula", "远侧胫腓联合", "纤维连接：韧带联合", group="下肢连接")
        j("tibiotalar", "tibia", "talus", "距小腿关节胫距部", "滑膜关节：铰链复合体", "movable", "下肢连接")
        j("fibulotalar", "fibula", "talus", "距小腿关节腓距部", "滑膜关节：铰链复合体", "movable", "下肢连接")
        j("subtalar.posterior", "talus", "calcaneus", "距跟后关节（解剖学距下关节）", group="下肢连接")
        j("talocalcaneonavicular.talocalcaneal", "talus", "calcaneus", "距跟舟关节距跟部（前、中关节面）", "滑膜关节：球窝复合体", group="下肢连接")
        j("talonavicular", "talus", "navicular", "距跟舟关节距舟部", "滑膜关节：球窝复合体", group="下肢连接")
        j("calcaneocuboid", "calcaneus", "cuboid", "跟骰关节", "滑膜关节：鞍状", group="下肢连接")
        j("cuboideonavicular", "cuboid", "navicular", "骰舟韧带联合", "纤维连接：韧带联合", group="下肢连接")
        cs = [("medial_cuneiform", "内侧楔骨"), ("intermediate_cuneiform", "中间楔骨"), ("lateral_cuneiform", "外侧楔骨")]
        for c, name in cs:
            j("cuneonavicular."+c, "navicular", c, "楔舟关节（"+name+"面）", group="下肢连接")
        for (a, an), (b, bn) in zip(cs, cs[1:]):
            j(f"intercuneiform.{a}.{b}", a, b, an+"—"+bn+"关节", group="下肢连接")
        j("cuneocuboid", "lateral_cuneiform", "cuboid", "外侧楔骰关节", group="下肢连接")
        for n, ts in [(1, ["medial_cuneiform"]), (2, ["medial_cuneiform", "intermediate_cuneiform", "lateral_cuneiform"]),
                      (3, ["lateral_cuneiform"]), (4, ["lateral_cuneiform", "cuboid"]), (5, ["cuboid"])]:
            for t in ts:
                tname = next(x["name"][1:] for x in bones if x["id"] == p+t)
                j(f"tmt{n}.{t}", t, f"metatarsal{n}", f"第{n}跗跖关节（{tname}面）", group="下肢连接")
        for i in range(2, 5):
            j(f"intermetatarsal{i}.{i+1}", f"metatarsal{i}", f"metatarsal{i+1}", f"第{i}—{i+1}跖骨底间关节", group="下肢连接")
        for part, met, name, group in [("hand", "metacarpal", "指", "上肢连接"), ("foot", "metatarsal", "趾", "下肢连接")]:
            for i in range(1, 6):
                j(f"{part}.mp{i}", f"{met}{i}", f"{part}_proximal{i}", f"第{i}"+("掌指" if part == "hand" else "跖趾")+"关节", "滑膜关节：椭圆", "movable", group)
                segments = ["proximal", "distal"] if i == 1 else ["proximal", "middle", "distal"]
                for n, (a,b) in enumerate(zip(segments, segments[1:])):
                    title = "指间" if name == "指" else "趾间"
                    title = title if i == 1 else ("近侧" if n == 0 else "远侧") + title
                    j(f"{part}.ip{i}.{n}", f"{part}_{a}{i}", f"{part}_{b}{i}", f"第{i}{name}{title}关节", "滑膜关节：铰链", "movable", group)
    joint("pubic_symphysis", "L.hip", "R.hip", "耻骨联合", "limited", "软骨连接：纤维软骨联合", "骨盆连接")


def build_teeth_and_soft_interfaces() -> None:
    tooth_names = ["中切牙", "侧切牙", "尖牙", "第一前磨牙", "第二前磨牙", "第一磨牙", "第二磨牙", "第三磨牙"]
    for q, zh, socket in [(1, "右上", "R.maxilla"), (2, "左上", "L.maxilla"),
                           (3, "左下", "mandible"), (4, "右下", "mandible")]:
        for i, name in enumerate(tooth_names, 1):
            ident = f"tooth{q}{i}"
            teeth.append(dict(id=ident, name=zh+name, region="恒牙", fdi=q*10+i, socket_bone=socket))
            joint("gomphosis."+ident, ident, socket, zh+name+"牙槽关节", "fixed", "纤维连接：嵌合（牙周膜）", "牙槽连接")
    nonosseous_structures.append(dict(id="atlas.transverse_ligament", name="寰椎横韧带", kind="ligament", owner_bone="C1"))
    joint("median_atlantoaxial.posterior", "C2", "atlas.transverse_ligament", "寰枢正中关节后腔（齿突—寰椎横韧带）", "movable", "滑膜关节：车轴复合体的韧带关节面", "非骨关节面", nonosseous_joints)
    for p, zh in SIDES:
        joint(p+"sternoclavicular.costal", p+"clavicle", p+"costal_cartilage1", zh+"胸锁关节第一肋软骨面", "movable", "滑膜关节：鞍状复合体", "非骨关节面", nonosseous_joints)
        nonosseous_structures.append(dict(id=p+"tfcc_disc", name=zh+"腕三角纤维软骨盘", kind="fibrocartilage", owner_bone=p+"radius"))
        joint(p+"disc_triquetral", p+"tfcc_disc", p+"triquetrum", zh+"桡腕关节关节盘—三角骨部（接触随姿势变化）", "movable", "滑膜关节：椭圆复合体的纤维软骨关节面", "非骨关节面", nonosseous_joints)
        variants.append(dict(condition="选择II型月骨时加入；I型月骨没有这个关节面", action="add", joint=dict(id=p+"carpal.lunate.hamate", a=p+"lunate", b=p+"hamate", name=zh+"月钩关节（II型月骨）", kind="limited", type="滑膜关节：平面", group=zh+"腕中关节")))
        variants.append(dict(condition="骰舟之间存在滑膜关节面时替换该侧韧带联合；不可重复相加", action="replace", replaces=p+"cuboideonavicular", joint=dict(id=p+"cuboideonavicular", a=p+"cuboid", b=p+"navicular", name=zh+"骰舟滑膜关节（变异）", kind="limited", type="滑膜关节：平面", group=zh+"骰舟连接")))


def mirror(ident: str) -> str:
    if ident.startswith("L."):
        return "R."+ident[2:]
    if ident.startswith("R."):
        return "L."+ident[2:]
    if ident.startswith("tooth"):
        return "tooth"+{"1":"2", "2":"1", "3":"4", "4":"3"}[ident[5]]+ident[6:]
    return ident


def validate() -> dict:
    boneids = {x["id"] for x in bones}
    toothids = {x["id"] for x in teeth}
    softids = {x["id"] for x in nonosseous_structures}
    assert len(bones) == len(boneids) == 206
    assert len(teeth) == len(toothids) == 32
    assert not (boneids & toothids or boneids & softids or toothids & softids)
    assert all(mirror(x) in boneids for x in boneids)
    assert sum(x.startswith("L.") for x in boneids) == 86
    assert sum(x.startswith("R.") for x in boneids) == 86
    assert all(x not in boneids for x in ["L.hand_middle1", "R.hand_middle1", "L.foot_middle1", "R.foot_middle1"])
    skullids = {x["id"] for x in bones if x["region"] == "颅骨"}
    skull_neighbors = defaultdict(set)
    for x in joints:
        if x["a"] in skullids and x["b"] in skullids:
            skull_neighbors[x["a"]].add(x["b"])
            skull_neighbors[x["b"]].add(x["a"])
    expected_skull_neighbors = {"frontal":12,"occipital":5,"sphenoid":12,"ethmoid":13,
                               "vomer":6,"mandible":2}
    for p,_ in SIDES:
        expected_skull_neighbors.update({p+k:v for k,v in dict(parietal=5,temporal=5,
            maxilla=9,zygomatic=4,nasal=4,lacrimal=4,palatine=6,inferior_nasal_concha=4).items()})
    assert {k:len(v) for k,v in skull_neighbors.items()} == expected_skull_neighbors
    allj = joints + nonosseous_joints
    assert len(allj) == len({x["id"] for x in allj})
    assert len(allj) == len({(frozenset((x["a"], x["b"])), x["name"], x["type"]) for x in allj})
    for rows, valid in [(joints, boneids|toothids), (nonosseous_joints, boneids|softids)]:
        mirrored = {(frozenset((x["a"], x["b"])), x["name"].replace("左", "#").replace("右", "#"), x["type"]) for x in rows}
        for x in rows:
            assert set(x) == {"id", "a", "b", "name", "kind", "type", "group"}
            assert isinstance(x["group"], str) and x["group"]
            assert x["a"] in valid and x["b"] in valid, x
            assert x["a"] != x["b"], x
            assert x["kind"] in {"fixed", "limited", "movable"}, x
            signature = (frozenset((mirror(x["a"]), mirror(x["b"]))), x["name"].replace("左", "#").replace("右", "#"), x["type"])
            assert signature in mirrored, ("missing mirror", x)
    # 每颗牙只列一次嵌合；舌骨无骨性关节；11、12肋无肋横突关节。
    assert sum(x["id"].startswith("gomphosis.") for x in joints) == 32
    assert all("hyoid" not in (x["a"], x["b"]) for x in allj)
    assert not any("costotransverse11" in x["id"] or "costotransverse12" in x["id"] for x in allj)
    assert sum(x["id"].startswith("disc.") for x in joints) == 23
    assert sum(".facet." in x["id"] for x in joints) == 46
    # 连接性检查包含真实肋软骨路径；所属骨边仅用于部件归属，绝不算关节。
    graph = defaultdict(set)
    for x in allj:
        graph[x["a"]].add(x["b"])
        graph[x["b"]].add(x["a"])
    for x in nonosseous_structures:
        graph[x["id"]].add(x["owner_bone"])
        graph[x["owner_bone"]].add(x["id"])
    reached, queue = set(), deque(["sacrum"])
    while queue:
        a = queue.popleft()
        if a not in reached:
            reached.add(a)
            queue.extend(graph[a] - reached)
    assert reached == (boneids | toothids | softids) - {"hyoid"}
    duplicate_pairs = defaultdict(list)
    for x in joints:
        duplicate_pairs[tuple(sorted((x["a"],x["b"])))].append(x["id"])
    return dict(
        bones=len(bones), teeth=len(teeth),
        bones_by_region=dict(Counter(x["region"] for x in bones)),
        left_bones=86, right_bones=86, midline_bones=34,
        joints=len(joints), bone_to_bone_relations=len(joints)-32, gomphoses=32,
        joints_by_group=dict(Counter(groups[x["id"]] for x in joints)),
        joints_by_kind=dict(Counter(x["kind"] for x in joints)),
        main_joint_groups=len({x["group"] for x in joints}),
        main_bone_to_bone_groups=len({x["group"] for x in joints if not x["id"].startswith("gomphosis.")}),
        nonosseous_structures=len(nonosseous_structures),
        nonosseous_relations=len(nonosseous_joints),
        nonosseous_joint_groups=len({x["group"] for x in nonosseous_joints}),
        combined_relations=len(allj),
        combined_joint_groups=len({x["group"] for x in allj}),
        combined_groups_excluding_teeth=len({x["group"] for x in allj if not x["id"].startswith("gomphosis.")}),
        nonosseous_by_group=dict(Counter(groups[x["id"]] for x in nonosseous_joints)),
        variant_operations=len(variants),
        isolated_bones=["hyoid"],
        skull_unique_neighbor_counts=expected_skull_neighbors,
        multi_structure_bone_pairs=[dict(bones=list(k), joints=v) for k,v in duplicate_pairs.items() if len(v)>1],
        checks=["206骨、32恒牙及86对双侧骨计数通过", "骨/牙/非骨结构ID互斥", "全部关节ID唯一、无同名同类型重复连接", "所有端点有效且无自连接", "左右结构镜像通过", "22块颅骨逐骨相邻骨数量核对通过", "23椎间盘、46关节突关节、无C1/C2椎间盘", "11、12肋无肋横突关节", "拇指及拇趾无中节骨", "包含非骨结构及部件归属后，除舌骨外全部节点连通"],
    )


def main() -> None:
    build_bones()
    build_skull()
    build_spine()
    build_thorax()
    build_limbs()
    build_teeth_and_soft_interfaces()
    report = validate()
    files = dict(bones=bones, teeth=teeth, joints=joints,
                 nonosseous_structures=nonosseous_structures,
                 nonosseous_joints=nonosseous_joints,
                 variants=variants, joint_groups=groups, validation=report,
                 joint_sources={x["id"]:joint_sources(x) for x in joints+nonosseous_joints},
                 references=REFERENCES)
    for name, data in files.items():
        (ROOT / (name + ".json")).write_text(json.dumps(data, ensure_ascii=False, indent=2)+"\n", encoding="utf-8")
    print(json.dumps({k:v for k,v in report.items() if k not in {"multi_structure_bone_pairs", "checks"}}, ensure_ascii=False, indent=2))
    print("全部解剖关系结构验证通过；详见 validation.json 与 SOURCES.md。")


if __name__ == "__main__":
    main()
