# 人类宏观结构连接组 | Human macroscale structural connectome

## 来源与署名

本目录的数据来自 Yasser Alemán-Gómez, Alessandra Griffa, Jean-Christophe Houde, Elena Najdenovska, Meritxell Bach Cuadra, Maxime Descoteaux and Patric Hagmann (2021). *Dataset: A multi-scale probabilistic atlas of the human connectome*, version 1, Zenodo. [DOI 10.5281/zenodo.4919132](https://doi.org/10.5281/zenodo.4919132). 

论文引用为 Alemán-Gómez Y, Griffa A, Houde JC, Najdenovska E, Magon S, Bach Cuadra M, Descoteaux M, Hagmann P (2022), *A multi-scale probabilistic atlas of the human connectome*. Scientific Data 9, 516. [DOI 10.1038/s41597-022-01624-8](https://doi.org/10.1038/s41597-022-01624-8).

该图谱使用 HCP 的 66 名健康成年受试者（22–36 岁）的扩散 MRI、T1 和 T2 图像绘制，经过非线性配准至 ICBM 2009c Nonlinear Asymmetric 标准空间，皮层基于 Desikan–Killiany 解剖分区，并包含细分丘脑和基底节结构。

**Dataset credit and licensing.** Atlas-derived data from the source dataset above are licensed under Creative Commons Attribution 4.0 International ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)), subject also to the WU-Minn HCP Consortium Open Access Data Use Terms for HCP-derived data. The full CC BY legal code and HCP Open Access Data Use Terms are provided in `CC-BY-4.0.txt` and `HCP-Open-Access-Terms-2013.pdf`. The HCP terms permit onward redistribution of derived data under the same terms. Include this notice and both terms files with any redistributed atlas-derived data or application containing those data. See the [official HCP Open Access Data Use Terms](https://www.humanconnectome.org/study/hcp-young-adult/document/wu-minn-hcp-consortium-open-access-data-use-terms).

The HCP acknowledgment (as required by the HCP data use terms) follows.

Data were provided in part by the Human Connectome Project, WU-Minn Consortium (Principal Investigators: David Van Essen and Kamil Ugurbil; 1U54MH091657) funded by the 16 NIH Institutes and Centers that support the NIH Blueprint for Neuroscience Research; and by the McDonnell Center for Systems Neuroscience at Washington University.

HCP methods reference — Van Essen DC et al. (2013), *The WU-Minn Human Connectome Project: an overview*. NeuroImage 80, 62–79. [DOI 10.1016/j.neuroimage.2013.05.041](https://doi.org/10.1016/j.neuroimage.2013.05.041).

**Adaptation and date.** 2026-12-19. We extracted the published scale 1 region coordinates, anatomical labels, connection-strength matrix, mean tract lengths and subject consistency. We converted indices to zero-based, retained the positive off-diagonal upper triangle, standardized label spellings, added anatomical categories and illustrative region-role flags, and rounded numerical literals to C++ single precision. The JSON preserves source numerical precision. Original matrices are retained in `raw_scale1.json`.

## 数据范围、权重及精度

- 95 个脑区由 68 个皮层分区、14 个丘脑核群、8 个基底节分区、4 个边缘系统分区与 1 个整体脑干分区组成。左、右半球各有 47 个分区，脑干居中。此版本的分区体系未覆盖小脑，也没有独立的视觉中继外侧膝状体、脑干小核群和单细胞级结构。
- 4,222 条区域间无向结构边。源矩阵给出的权重单位为重建流线的平均数。实测每条边的权重乘以 `subjects_present` 接近整数，因此平均值对应观测到该边的受试者；`subjects_present` 记录有至少一条流线的受试者人数，范围 1–66。`length_mm` 是原始流线平均路径长度（21.66–199.76 mm），不是脑区中心间直线距离。
- 图中每个节点是一个群体脑区中心。坐标采用 MNI ICBM 2009c RAS+ 毫米坐标，X 向右、Y 向前、Z 向上。人体模型绘图可根据头部尺寸统一缩放。源权重的最大值 10,851.15，中位数约 8.56，直接用于大规模模拟时需要考虑尺度和分布偏斜。图形线宽可以使用 `log1p` 作为显示变换。若模型需要概率、突触数量或传导增益，应在模型中独立定义并保留源权重含义。
- 扩散 MRI 和纤维追踪提供宏观白质路径估计。结果受体素分辨率、追踪算法、路径交叉、种子选择及分区边界等影响；有假阳性和假阴性。结构数据不提供神经递质、兴奋/抑制符号、真实信号传播方向、单细胞动力学或任务功能。程序中的持续活动、抑制、记忆、注意和实际动作属于另外实现的数学模型。
- 论文报告的 4,222 条边与原始上三角完全吻合。下三角另有两处单受试者记录（索引 30–50 和 32–50），上三角对应项缺失。为复现论文的边列表，运行图采用上三角；原始 JSON 保留矩阵双方、对角项、缺失值和一致性计数。
- 图谱 95 个脑区坐标均唯一、有限，半球与 X 符号一致。有效 4,222 条边的权重与长度均有限且为正，矩阵上下三角在这些边完全相同，图连通。`validation.json` 保存检查结果。

## 角色映射与使用建议

`Node.roles` 是手工设置的非排他性脑区功能标志，方便用于刺激位置、状态观察和运动控制。根据基础神经解剖学生理知识配置，未由该扩散 MRI 数据测量。`label` 是规范英文脑区名称，`hemisphere` 是 `L`（左）、`R`（右）、`M`（中线），两侧同名皮层可通过半球区分。角色映射覆盖双侧，语言优势半球未从源数据获得。具体每区映射和编号见 `atlas.json`。

| 位 | 建议用途 | 代表结构 |
| --- | --- | --- |
| 0 | visual 视觉 | 距状裂周围皮层、楔叶、外侧枕叶、枕颞联合区、丘脑枕 |
| 1 | auditory 听觉 | 颞横回、颞上回及颞上沟周围 |
| 2 | somatosensory 躯体感觉 | 中央后回、中央旁小叶、丘脑腹后群 |
| 3 | motor 运动 | 中央前回、中央旁小叶、额叶运动联合区、壳核、苍白球、丘脑腹外侧核和脑干 |
| 4 | attention 注意 | 顶上、顶下小叶、额叶关联区、丘脑枕及扣带皮层 |
| 5 | decision 决策 | 额极、额中回、眶额皮层、前扣带、尾状核、丘脑背内侧核 |
| 6 | memory 记忆 | 海马、内嗅皮层、海马旁回、后扣带及关联皮层 |
| 7 | arousal 觉醒 | 脑干及丘脑中央外侧群 |
| 8 | affect 情绪 | 杏仁核、伏隔核、眶额皮层、岛叶和前扣带 |
| 9 | vestibular 前庭 | 脑干、岛叶、缘上回和颞叶关联区 |
| 10 | language 语言 | 额下回三角部、盖部及颞顶联合区 |

基础角色参考资料 — [NLM Neuroanatomy: Cerebral Cortex](https://www.ncbi.nlm.nih.gov/books/NBK537247/), [NLM Functional Regions of the Cerebral Cortex](https://www.ncbi.nlm.nih.gov/books/NBK603724/table/article-148754.table1/), [Purves et al., The Primary Motor Cortex](https://www.ncbi.nlm.nih.gov/books/NBK10962/), [Purves et al., The Internal Anatomy of the Cerebral Hemispheres and Diencephalon](https://www.ncbi.nlm.nih.gov/books/NBK10889/). 图谱各脑区属于多条相互联系的功能通路，角色字段为程序建模的入口与可视化语义。

## Reproducing the data | 复现数据

`import_atlas.py` generates `raw_scale1.json`, `atlas.json`, `Atlas.inc` and `validation.json` from the source HDF5 or shipped extracted raw JSON. The dataset's [archived file listing](https://zenodo.org/records/4919132) and accompanying README describe all field names. The full upstream ZIP is 5.24 GB, and the scale 1 member is 451,005,062 compressed bytes, 1,359,922,905 uncompressed bytes. For this application all required header and matrices occupy the first 177,961 bytes of that HDF5 member. We verified each HDF5 dataset's physical extent before reading and retained an exact ZIP byte range as `source_scale1_prefix.bin` (262,242 bytes, SHA-256 `c4b1b56fe359df1841501df7f82aa59ec9cbc6484df2579f4e6bba08a0d34db7`).

This exact range was taken from the authors' publicly accessible archive with HTTP range requests. Its use does not require downloading whole-brain voxelwise trajectories. To retrieve the same prefix directly:

```sh
curl -fL --range 76-262317 'https://zenodo.org/api/records/4919132/files/probconnatlas.zip/content' -o source_scale1_prefix.bin
python3 -m pip install h5py numpy
python3 import_atlas.py source_scale1_prefix.bin
```

The script verifies the prefix hash and ZIP member name, inflates the available bytes, pads the temporary HDF5 storage sparsely to its declared file size, checks that every input dataset lies wholly in the downloaded bytes, and reads the exact source arrays. The source arrays from this compact prefix were independently replayed to produce byte-identical output. For regeneration without HDF5 libraries, `python3 import_atlas.py raw_scale1.json` is sufficient. The compact ZIP prefix is intended for the import script, since the omitted portion contains voxel-level tract geometries.
