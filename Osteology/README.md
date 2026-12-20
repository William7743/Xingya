# BodyParts3D 成人骨骼网格

该目录提供 199 块互不冒名重复的成人骨骼网格，另有 28 颗恒牙。全部源于
BodyParts3D v3.0 / 20110915 的同一男性人体，沿用共同的解剖世界坐标和原比例。
未用镜像或复制网格伪造缺失骨。**不应对外宣称这里已有206块扫描骨或32颗扫描牙。**

## 文件和加载协议

- `bones.mesh`：无文件头、无 padding 的连续 little-endian 二进制数据。
- `meshes.json`：数组，顺序与二进制完全一致。每项先读 `vertices * 3` 个 float32
  （xyz），接着读 `triangles * 3` 个 uint32。索引从当前网格第0个顶点开始，
  **不是整个文件的全局顶点索引**。下一块紧接在当前索引缓冲后。
- 每项包括 `id`, `vertices`, `triangles`, `min`, `max`, `source`。
  `source` 是原始 FMA ID；胸骨为三个 FMA ID 用 `+` 串接。
- `sources.json`：每项的英文源名称、FMA ID、固定上游提交和URL。
- `transform.json`：源坐标变换矩阵、平移、缩放及坐标说明。
- `validation.json`：二进制长度、有限坐标、有效索引、无重复网格/顶点/三角形、朝向检查。
- `quality.json`：逐网格 watertight / winding consistency / signed volume 检查。
- `missing.json`：明确缺失的7骨及4牙，便于程序另行补全并注明补全来源。

网格顺序为骨骼在前、牙齿在后。牙ID `tooth11` 等使用 FDI 编号且**不计入206骨**。
胸骨由柄、体和剑突组合为一个逻辑网格，其中可保留多个连接分量；骶骨和髋骨不拆计。

## 坐标和姿势

所有顶点以米为单位。Y正方向向上，X正方向为人体解剖左侧（正面观看的屏幕右侧），
Z正方向向前（朝观众）。源坐标轴为X解剖左、Y后、Z上，转换为 `(x,z,-y)`。
同一个刚性旋转、平移和等比缩放应用于全部网格；没有逐骨居中、拉伸或改变关节位置。
全组脚底最低点为Y=0，骨架最高点Y约1.7（简化后的实际值为1.699953），X/Z整体包围盒居中。
源姿势为自然下垂双臂，属于骨骼展示姿势，动画必须自行做关节重定向。
每个网格的 `min` / `max` 在转换后的共享世界坐标中，不能直接当作局部包围盒。

## 缺失和限制

199块源骨 = 标准206块减去左右锤骨、砧骨、镫骨（6块）和尾骨（1块）。
28颗源牙缺少 `tooth18`, `tooth28`, `tooth38`, `tooth48`（第三磨牙）。
缺失部件未被复制、猜测或计入原始扫描网格。需要补全的几何应标为示意建模。
人体骨骼总数随个体和计数法可变，本映射采用常见成人206骨约定。
上游建模及局部拓扑本身可能含不封闭表面，质量记录保留实际结果；此包用于视觉展示。

## 复现

需要 Python 3.11、curl、uv；只把依赖和下载文件放在本目录的 `cache/`：

```sh
uv pip install --python python3.11 --target cache/lib numpy==2.4.6 scipy==1.17.1 trimesh==5.2.5 fast-simplification==0.2.0
python3.11 build_meshes.py --budget 280000
```

运行位置应为本目录；脚本自身解析路径，亦可从别处指定脚本绝对路径运行。
原STL用固定Git提交下载，可用 `--download-only` 只下载。源标签表用于可审查的FMA映射。
可运行 `python3.11 validate_meshes.py` 检查整个输出。需要额外的可视化检查时，
安装 `uv pip install --python python3.11 --target cache/lib matplotlib==3.11.2`，再运行
`python3.11 validate_meshes.py --render`；预览保存为 `cache/preview.png`。

简化为 quadric error edge collapse，随后去重和修复法线方向。分配预算优先保留
小骨基本面数，并依据原表面积分配剩余面数。源形状比例、世界位置不作独立调整。

## 许可和署名

网格及衍生网格遵循 [CC BY-SA 2.1 Japan](https://creativecommons.org/licenses/by-sa/2.1/jp/)。
应用内与分发包中应保留以下署名及许可链接：

> BodyParts3D, (c) The Database Center for Life Science licensed under CC Attribution-Share Alike 2.1 Japan.

来源为 [BodyParts3D](https://dbarchive.biosciencedbc.jp/en/bodyparts3d/)，STL转换镜像为
[Kevin-Mattheus-Moerman/BodyParts3D](https://github.com/Kevin-Mattheus-Moerman/BodyParts3D)，
固定提交 `2c83c698788cff57f6317bddcf712e7acfbea7d8`。
详细署名、改动说明、数据库论文与许可沿革见 `LICENSE-meshes.txt`。
`build_meshes.py` 是本任务编写的复现工具；上游网格许可不能误写为镜像代码的MIT许可。
