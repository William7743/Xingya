# 星芽 · 单字笔画数据

此目录的 medians.xy 为独立的汉字数据，适用随附的文鼎公众授权书（Arphic Public License）。任何接收者都可以依照该授权书自由使用、复制、修改和分发此数据。数据不附带准确性或适用性保证。保留 COPYING 和 APL 中的完整原文。

原始项目为 [Make Me a Hanzi](https://github.com/skishore/makemeahanzi/tree/bddc96d41bef78427ed0e034e9f7e31d71fd1b92)，来自文鼎 Arphic PL KaitiM GB 与 Arphic PL UKai 字型。Copyright 1999 Arphic Technology Co., Ltd. 相关贡献者见上游项目说明。

2026 年 12 月 20 日，星芽将 [graphics.txt](https://raw.githubusercontent.com/skishore/makemeahanzi/bddc96d41bef78427ed0e034e9f7e31d71fd1b92/graphics.txt) 的 character、medians 字段改编为按 Unicode 码位索引的有序笔画中心线，用单精度浮点数表示原坐标，保留输入顺序。教学用中线并不能保证每个笔顺都符合书写规范。未采用词典条目或注释。完整修改数据在本目录，可单独复制。

复现时将上述 graphics.txt 与 convert.py 放在一起，运行 python3 convert.py。脚本首先检查输入 SHA-256。文件头 508 字节为修改声明，接小端 UInt32 条目数。索引为每条两个小端 UInt32，依次记录码位、数据偏移。每字首字节为笔画数，每笔首字节为点数，后面依次为小端 Float32 的 x 与 y。程序在运行中按笔顺分段生成三维目标并解算手臂，不保存固定运动视频。
