# 解剖补全网格（程序自建，非扫描）

本目录提供七块独立骨（左右锤骨、砧骨、镫骨、尾骨）及四颗独立第三磨牙。
ID与 `../../Atlas/bones.json`、`teeth.json` 一致。七骨加原包199骨按常见成人
计数约定合计206；四牙加原包28牙合计32，牙不计入206骨。

这些是为可视化构造的**原创程序化解剖近似**，不是来自该个体的扫描，也没有使用
复制球体替代不同骨。骨干、突起、牙冠、牙根由独立尺寸的隐式形状组合，提取等值面、
保形简化并修正法线。输出为世界坐标float32时，极少数小于浮点精度的三角形采用0.5微米级顶点扰动保留拓扑，避免删面造成孔洞。左右耳采用理想镜像近似，不能解释为该个体的真实双侧形态。

## 必须采用的骶骨替换

原FMA16202网格虽然标为sacrum，第四对骶孔以下仍带有尾骨样分节尾段。
若保留这段并再加一块尾骨，会重复显示。原数据不修改：

1. 普通原包网格照常加载。
2. **以 `sacrum.mesh` / `sacrum.json` 的同名 `sacrum` 替换原骶骨显示对象。**
3. 追加 `bones.mesh` / `meshes.json` 的11个对象。

替换网格仅裁去原骶骨Y<0.857米部分并封闭切口，保留所有上部原顶点的世界位置。
尾骨基底放置于Y=0.8566米，向下延伸约33毫米、向前弯约10毫米，带Co1横突及上角，
保留四节轮廓但作为一块逻辑骨。0.857米分界是根据四对骶孔及细尾形态选择的示意边界，
不是经过影像分割确认的该个体骶尾关节。参考同FMA概念的公开BodyParts3D模型同时归类为
[骶骨和尾骨](https://commons.wikimedia.org/wiki/File:BodyParts3D_FJ6484_Sacrum.stl)，
但该页面是v4.3，不能单凭它证明本地v3.0模型的精确边界。
详见 `sacrum_README.md` 与 `sacrum_validation.json`。

## 形态与配准

- 锤骨：膨大的头、颈、弯曲渐细的柄、前突和外侧突；总体长约8.5毫米。
- 砧骨：体、向后的短脚、向下内侧的长脚及豆状突。
- 镫骨：头、两条分开的骨脚和椭圆底板，中间镫孔为真实拓扑孔洞。
- 听小骨以颞骨外耳道的正交切片作为局部标志，置于通道内侧上方，
  从外侧锤骨向内侧镫骨排列。原颞骨无法解析完整鼓室和卵圆窗，因此是区域级配准，
  不保证与缺失的中耳内表面严密接触，也不作为耳科手术/听觉力学模型。
- 上第三磨牙采用较小、近心形的三尖牙冠与较短融合根干/三根末端；
  下第三磨牙采用四尖牙冠与融合根干/双根末端。咬合面有牙尖和中央沟。
- 牙列位置读取原第一、第二磨牙咬合部顶点，以局部弓切向向远中外推，
  接续原始咬合曲线。展示理想萌出状态；没有声称原个体有这四颗牙，
  也没有建立牙槽窝或证实第三磨牙的骨内空间。

世界单位米，X正=解剖左，Y正=上，Z正=前，和原包完全共坐标；没有再次归一化或居中。
`registration.json` 记录定位参考、锚点及局限。

## 数据协议

`meshes.json` 为数组，每项包含 `id`, `vertices`, `triangles`, `min`, `max`, `source`。
`bones.mesh` 无文件头与padding，按数组顺序逐网格写：
`vertices*3` 个小端float32 XYZ，随后 `triangles*3` 个小端uint32三角面索引。
所有索引从本块的0开始。`sacrum.json` / `sacrum.mesh` 使用相同协议。
`source=PROCEDURAL-ANATOMICAL-APPROXIMATION-v1` 明确区别于原包FMA扫描/衍生网格。
牙齿和骨骼均可按ID单独选中、绑定和动画。细小骨骼仍按真实毫米量级显示，没有为可见性放大。

## 可复现与检查

依赖使用父目录已安装的 `cache/lib`：numpy 2.4.6、trimesh 5.2.5、
fast-simplification 0.2.0；`--render`另用matplotlib 3.11.2，只使用Agg离屏渲染，不开窗口。

```sh
python3.11 work/Live/Osteology/Extras/build_sacrum.py
python3.11 work/Live/Osteology/Extras/build_extras.py --render
python3.11 work/Live/Osteology/Extras/validate_extras.py
```

脚本解析自己的路径，可从任意目录启动。构建会重新写本目录交付物，绝不修改原数据。
`validation.json` 包含逐网格有限坐标、局部索引、封闭性、朝向、正体积、连接分量、
退化面、Euler数、世界尺寸、字节数与校验和；`preview.png` 为六格验证图。
每块补全网格只有一个连通分量，镫骨的孔不会被封闭。

## 来源与近似依据

下列来源用于核验解剖特征，不曾下载或复制其几何/插图；核验日期2026-12-19。

- [US Army Research Laboratory, Basic Anatomy of the Hearing System](https://usaarl.health.mil/assets/docs/hmds/Section-15-Chapter-8-Ear-Anatomy.pdf)：耳骨链和锤骨8–9毫米、镫骨约3毫米尺度。
- [Kenhub, Auditory ossicles](https://www.kenhub.com/en/library/anatomy/auditory-ossicles)：三骨的头、柄、骨脚、底板及外侧至内侧排列。
- [TeachMeAnatomy, Coccyx](https://teachmeanatomy.info/pelvis/bones/coccyx/)：尾骨基底、末尖、第一节横突与上角、骶尾关节；四节是常用示意，实际有变异。
- [University of Al-Maarif, Dental Anatomy Lecture 12](https://learning-space.uoa.edu.iq/sites/default/files/2024-10/Dental%20anatomy.%20Lec.%2012.pdf)：上第三磨牙较小、常为三尖心形、牙根较短且趋于融合。
- [Wiley, Oral Embryology, Histology and Anatomy excerpt](https://catalogimages.wiley.com/images/db/pdf/9780470658376.excerpt.pdf)：第三磨牙牙根融合、根尖向远中弯曲的常见形态。

原始BodyParts3D数据及裁切骶骨必须保留原署名与
[CC BY-SA 2.1 Japan](https://creativecommons.org/licenses/by-sa/2.1/jp/)许可：
BodyParts3D, (c) The Database Center for Life Science licensed under CC Attribution-Share Alike 2.1 Japan.
本目录新增程序化模型作为该展示包的补充同样采用该许可分发，并明确标注由程序自建。

## 本次交付验证结果

11件补全共38,252顶点、76,468三角面、1,376,640字节；所有对象封闭、绕向一致、正体积、单连通，无退化三角面。两个镫骨Euler数为0（保留镫孔），其余补全为2。独立回读 `validate_extras.py` 验证Atlas集合严格匹配206骨+32牙，无缺失和新增重复ID。`replay_validation.json`记录实际导出二进制校验和，`sacrum_validation.json`单独记录替换骶骨检查。
