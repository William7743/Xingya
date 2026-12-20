# 非破坏骶骨替换网格

此派生网格用于替换父目录中的 `sacrum`，**不要同时显示两个骶骨网格**。
父目录所有文件均未修改。加载本目录 `sacrum.json` 和 `sacrum.mesh` 后，
按照同一逻辑ID覆盖原 `sacrum`；随后加载 `meshes.json` / `bones.mesh` 中的独立尾骨。

## 原因与处理

上游文件虽标注 `FMA16202` / sacrum，但正交检查可见四对骶孔下还有多节前弯尾段，
因此不能在其最低端再追加整个尾骨。当前派生处理保留世界坐标Y≥0.857米的原表面，
对唯一20顶点截面环做18个三角面的平面封口。保留区域的原顶点坐标不变，
共享切边交点避免裂缝。此方法是根据表面轮廓做的近似解剖分离，**不是新增扫描或经临床确认的分割**。
截面是人工平面，不代表真实骶尾关节面。原模型尾段的一处开放三角形也随尾段去除。

尾骨拟合接口中心约(-0.00032,0.8566,-0.09286)米，与骶骨切面保留0.4毫米间隔。
骶骨切面X范围[-0.01052,0.00988]米，Z范围[-0.09804,-0.08768]米。

## 文件协议与复现

- `sacrum.json`：含1项的数组，`id=sacrum`，字段与父包完全一致。
- `sacrum.mesh`：无头、无填充，先1398个float32 xyz顶点，再2824个uint32三角面；全部小端，面索引为当前网格局部索引。
- `build_sacrum.py`：Python 3.11与numpy；可使用父目录已有cache/lib依赖。
- `sacrum_validation.json`：序列化后回读验证记录。
- `sacrum_preview.png`：前面、侧面与下方切面可视核验；浅蓝轮廓仅表示已移除的原尾段。

```sh
python3.11 work/Live/Osteology/Extras/build_sacrum.py --render
```

验证通过：50,664字节与协议匹配；1个连通分量；边界边0；非流形边0；
闭合与绕向一致；正体积；无退化三角形；新增截面全部朝下；原包SHA256不变。
重复运行产生同一二进制。可选 `--render` 还需要matplotlib，不影响基本构建。

## 来源与许可

源网格沿用父包 `FMA16202`，固定上游提交
`2c83c698788cff57f6317bddcf712e7acfbea7d8`。

BodyParts3D, (c) The Database Center for Life Science licensed under
[CC Attribution-Share Alike 2.1 Japan](https://creativecommons.org/licenses/by-sa/2.1/jp/)。
本派生几何沿用同一许可；改动为移除尾段与新增平面封口。

来源：[BodyParts3D](https://dbarchive.biosciencedbc.jp/en/bodyparts3d/)、
[固定转换镜像](https://github.com/Kevin-Mattheus-Moerman/BodyParts3D/tree/2c83c698788cff57f6317bddcf712e7acfbea7d8)。
尾骨合并的旁证：[Wikimedia FJ6484/FMA16202](https://commons.wikimedia.org/wiki/File:BodyParts3D_FJ6484_Sacrum.stl)
同时属于Human sacrum和Human coccyx类别；
[BodyParts3D图谱的Known Limitations](https://github.com/jixiangying/skeleton/)
也提及尾骨可能归于骶骨。旁证不能代替医学分割验证。
