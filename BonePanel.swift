import Cocoa

private let boneInk=rgb(0xf4efff),boneMuted=rgb(0xaaa5c0),boneDim=rgb(0x817b99)
private let boneCyan=rgb(0x8de9e6),boneRose=rgb(0xf3a9cd),boneViolet=rgb(0xc5b0ee)

private func boneRound(_ r:R,_ radius:G,_ color:C,_ edge:C?=nil) {
    let path=NSBezierPath(roundedRect:r,xRadius:radius,yRadius:radius)
    color.setFill();path.fill()
    if let edge=edge {edge.setStroke();path.lineWidth=1;path.stroke()}
}
private func boneText(_ text:String,_ r:R,_ size:G,_ color:C,_ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left) {
    let style=NSMutableParagraphStyle();style.alignment=align;style.lineBreakMode = .byTruncatingTail
    (text as NSString).draw(in:r,withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color,.paragraphStyle:style])
}

// The atlas is an anatomical connection table, not a count of independently movable joints.
// Read each row defensively, so a missing optional table does not hide valid bone records.
struct BoneAtlasEntry {
    let id:String,name:String,region:String
}
struct BoneAtlasConnection {
    let id:String,name:String,a:String,b:String,kind:String,type:String,group:String,region:String
}
final class BoneAtlasStore {
    private(set) var bones:[BoneAtlasEntry]=[]
    private(set) var connections:[BoneAtlasConnection]=[]
    private(set) var mainConnections:[BoneAtlasConnection]=[]
    private(set) var additionalConnections:[BoneAtlasConnection]=[]
    private(set) var mainGroupCount=0
    private(set) var hasCompleteGrouping=true
    private(set) var names:[String:String]=[:]
    private(set) var owners:[String:String]=[:]
    private(set) var teethCount=0
    private(set) var unavailable:[String]=[]
    private var boneIDs=Set<String>()
    init(url:URL?) {
        func rows(_ file:String)->[[String:Any]] {
            guard let url=url,
                  let data=try? Data(contentsOf:url.appendingPathComponent(file+".json")),
                  let rows=(try? JSONSerialization.jsonObject(with:data)) as? [[String:Any]] else {
                unavailable.append(file);return []
            }
            return rows
        }
        for row in rows("bones") {
            guard let id=row["id"] as? String,!id.isEmpty,let name=row["name"] as? String,!name.isEmpty,!boneIDs.contains(id) else {continue}
            bones.append(BoneAtlasEntry(id:id,name:name,region:row["region"] as? String ?? "其他"))
            boneIDs.insert(id);names[id]=name
        }
        for row in rows("nonosseous_structures") {
            guard let id=row["id"] as? String else {continue}
            names[id]=row["name"] as? String ?? id
            if let owner=row["owner_bone"] as? String {owners[id]=owner}
        }
        var teeth=Set<String>()
        for row in rows("teeth") {
            guard let id=row["id"] as? String else {continue}
            teeth.insert(id);names[id]=row["name"] as? String ?? id
            // A tooth is not one of the 206 bones. Highlight its actual socket bone.
            if let owner=row["socket_bone"] as? String {owners[id]=owner}
        }
        teethCount=teeth.count
        var broadGroups:[String:String]=[:]
        if let url=url,let data=try? Data(contentsOf:url.appendingPathComponent("joint_groups.json")),
           let value=(try? JSONSerialization.jsonObject(with:data)) as? [String:String] {broadGroups=value}
        var seen=Set<String>()
        let mainRows=rows("joints"),otherRows=rows("nonosseous_joints")
        let mainIDs=Set(mainRows.compactMap{$0["id"] as? String})
        for row in mainRows+otherRows {
            guard let id=row["id"] as? String,let a=row["a"] as? String,let b=row["b"] as? String,!seen.contains(id) else {continue}
            seen.insert(id)
            connections.append(BoneAtlasConnection(id:id,name:row["name"] as? String ?? id,a:a,b:b,
                kind:row["kind"] as? String ?? "",type:row["type"] as? String ?? "连接",
                group:row["group"] as? String ?? "",region:broadGroups[id] ?? "其他连接"))
        }
        mainConnections=connections.filter{mainIDs.contains($0.id) && boneIDs.contains($0.a) && boneIDs.contains($0.b)}
        let primaryIDs=Set(mainConnections.map(\.id))
        additionalConnections=connections.filter{!primaryIDs.contains($0.id)}
        hasCompleteGrouping=mainConnections.allSatisfy{!$0.group.isEmpty}
        mainGroupCount=Set(mainConnections.map(\.group).filter{!$0.isEmpty}).count
    }
    func boneID(for id:String)->String? {
        var cursor=id,visited=Set<String>()
        while !visited.contains(cursor) {
            if boneIDs.contains(cursor) {return cursor}
            visited.insert(cursor)
            guard let owner=owners[cursor] else {return nil};cursor=owner
        }
        return nil
    }
    func highlightIDs(_ connection:BoneAtlasConnection)->[String] {
        var result:[String]=[]
        for id in [connection.a,connection.b] {
            if let bone=boneID(for:id),!result.contains(bone) {result.append(bone)}
        }
        return result
    }
    func matches(_ query:String,in values:[String])->Bool {
        let terms=query.split(whereSeparator:{$0.isWhitespace}).map(String.init)
        let text=values.joined(separator:" ")
        return terms.allSatisfy {text.range(of:$0,options:[.caseInsensitive,.diacriticInsensitive]) != nil}
    }
}

private final class BoneButton:NSButton {
    var selected=false {didSet {needsDisplay=true}}
    var tint=boneCyan
    var compact=false
    override var isFlipped:Bool {true}
    override var mouseDownCanMoveWindow:Bool {false}
    init(_ title:String,_ frame:R,_ identifier:String) {
        super.init(frame:frame);self.title=title;self.identifier=NSUserInterfaceItemIdentifier(identifier)
        isBordered=false;setButtonType(.momentaryPushIn);font = .systemFont(ofSize:11,weight:.medium)
        setAccessibilityLabel(title)
    }
    required init?(coder:NSCoder){fatalError()}
    override func draw(_ dirtyRect:R) {
        let down=cell?.isHighlighted == true
        let fill=selected ? tint.withAlphaComponent(down ? 0.24:0.13):rgb(0xffffff,down ? 0.09:0.025)
        boneRound(bounds.insetBy(dx:0.5,dy:0.5),compact ? 7:9,fill,
                  selected ? tint.withAlphaComponent(0.46):rgb(0xa79bc7,0.16))
        boneText(title,R(x:3,y:(bounds.height-17)/2,width:bounds.width-6,height:17),compact ? 10.5:11.5,
                 isEnabled ? (selected ? tint:boneMuted):boneDim,.medium,.center)
    }
}

private final class BoneTableRow:NSTableRowView {
    override func drawSelection(in dirtyRect:NSRect) {
        boneRound(bounds.insetBy(dx:3,dy:1),7,boneCyan.withAlphaComponent(0.10),boneCyan.withAlphaComponent(0.25))
        boneRound(R(x:3,y:6,width:2,height:bounds.height-12),1,boneCyan)
    }
}

private final class BoneRowCell:NSTableCellView {
    let nameField=NSTextField(labelWithString:"")
    let idField=NSTextField(labelWithString:"")
    let tagField=NSTextField(labelWithString:"")
    override var isFlipped:Bool {true}
    override init(frame:R) {
        super.init(frame:frame)
        for field in [nameField,idField,tagField] {
            field.isEditable=false;field.isSelectable=false;field.lineBreakMode = .byTruncatingTail
            addSubview(field)
        }
        nameField.font = .systemFont(ofSize:11.5,weight:.medium);nameField.textColor=boneInk
        idField.font = .monospacedSystemFont(ofSize:9,weight:.regular);idField.textColor=boneMuted
        tagField.font = .systemFont(ofSize:9,weight:.regular);tagField.textColor=boneDim;tagField.alignment = .right
    }
    required init?(coder:NSCoder){fatalError()}
    override func layout() {
        super.layout()
        nameField.frame=R(x:12,y:4,width:max(1,bounds.width-100),height:17)
        idField.frame=R(x:12,y:21,width:max(1,bounds.width-22),height:14)
        tagField.frame=R(x:bounds.width-88,y:6,width:76,height:14)
    }
}

final class BoneInspectorView:NSView,NSTableViewDataSource,NSTableViewDelegate,NSSearchFieldDelegate {
    static let size=NSSize(width:410,height:565)
    let atlas:BoneAtlasStore
    var onSelect:([String])->Void={_ in}
    var onMode:(Int)->Void={_ in}
    var onRotate:(Float)->Void={_ in}
    var onClose:()->Void={}
    private(set) var mode=1
    private(set) var tab=0
    private var selectedBone:String?
    private var selectedJoint:String?
    private var boneFilter:String?
    private var updating=false
    private var filteredBones:[BoneAtlasEntry]=[]
    private var filteredJoints:[BoneAtlasConnection]=[]
    private var modeButtons:[BoneButton]=[]
    private var tabButtons:[BoneButton]=[]
    private let search=NSSearchField(frame:R(x:18,y:141,width:374,height:29))
    private let category=NSPopUpButton(frame:R(x:18,y:179,width:180,height:25),pullsDown:false)
    private let bonePicker=NSPopUpButton(frame:R(x:205,y:179,width:187,height:25),pullsDown:false)
    private let countLabel=NSTextField(labelWithString:"")
    private let table=NSTableView(frame:.zero)
    private let scroll=NSScrollView(frame:R(x:18,y:212,width:374,height:201))
    private let emptyLabel=NSTextField(wrappingLabelWithString:"")
    private let detailName=NSTextField(labelWithString:"选择一块骨头")
    private let detailID=NSTextField(labelWithString:"")
    private let detailDescription=NSTextField(labelWithString:"点击列表，在星芽身上查看位置。")
    private let related=BoneButton("相关连接 →",R(x:306,y:423,width:85,height:24),"related")
    private let clear=BoneButton("清除",R(x:351,y:107,width:41,height:25),"clear")
    private let rotation=NSSlider(value:0,minValue:-180,maxValue:180,target:nil,action:nil)
    private let angleLabel=NSTextField(labelWithString:"0°")
    private let reset=BoneButton("复位",R(x:341,y:508,width:51,height:25),"reset")
    override var isFlipped:Bool {true}
    override var mouseDownCanMoveWindow:Bool {true}
    init(atlas:BoneAtlasStore) {
        self.atlas=atlas
        super.init(frame:R(origin:.zero,size:Self.size))
        appearance=NSAppearance(named:.darkAqua);wantsLayer=true;layer?.cornerRadius=20;layer?.masksToBounds=true
        for (i,title) in ["原貌","透视骨骼","仅骨骼"].enumerated() {
            let button=BoneButton(title,R(x:18+G(i)*127,y:67,width:120,height:29),"mode\(i)")
            button.target=self;button.action=#selector(modePressed(_:));button.tag=i
            modeButtons.append(button);addSubview(button)
        }
        for (i,title) in ["骨骼","关节连接","更多结构"].enumerated() {
            let button=BoneButton(title,R(x:18+G(i)*99,y:107,width:92,height:25),"tab\(i)")
            button.compact=true;button.tint=i == 0 ? boneCyan:boneRose
            button.target=self;button.action=#selector(tabPressed(_:));button.tag=i
            tabButtons.append(button);addSubview(button)
        }
        let close=BoneButton("×",R(x:369,y:17,width:23,height:23),"close")
        close.compact=true;close.target=self;close.action=#selector(closePressed);close.setAccessibilityLabel("关闭骨骼与关节面板")
        addSubview(close)
        search.identifier=NSUserInterfaceItemIdentifier("search");search.delegate=self
        search.placeholderString="搜索中文名称或 ID";search.font = .systemFont(ofSize:12)
        search.sendsSearchStringImmediately=true;search.sendsWholeSearchString=false
        search.focusRingType = .default;search.setAccessibilityLabel("搜索骨骼或关节连接")
        addSubview(search)
        for popup in [category,bonePicker] {
            popup.font = .systemFont(ofSize:10.5);popup.bezelStyle = .rounded
            popup.target=self;popup.action=#selector(filterPressed(_:));addSubview(popup)
        }
        category.identifier=NSUserInterfaceItemIdentifier("category");category.setAccessibilityLabel("解剖分区")
        bonePicker.identifier=NSUserInterfaceItemIdentifier("boneFilter");bonePicker.setAccessibilityLabel("按骨筛选连接")
        bonePicker.addItem(withTitle:"所有骨的连接")
        for bone in atlas.bones {
            bonePicker.addItem(withTitle:bone.name+" · "+bone.id)
            bonePicker.lastItem?.representedObject=bone.id
        }
        countLabel.frame=R(x:205,y:184,width:184,height:17);countLabel.font = .systemFont(ofSize:10.5)
        countLabel.alignment = .right;countLabel.textColor=boneDim;addSubview(countLabel)
        let column=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("entry"));column.width=366
        table.addTableColumn(column);table.headerView=nil;table.rowHeight=39;table.intercellSpacing=NSSize(width:0,height:1)
        table.style = .plain;table.backgroundColor = .clear;table.gridStyleMask=[];table.selectionHighlightStyle = .regular
        table.usesAlternatingRowBackgroundColors=false;table.allowsMultipleSelection=false;table.allowsEmptySelection=true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle;table.delegate=self;table.dataSource=self
        table.identifier=NSUserInterfaceItemIdentifier("records");table.setAccessibilityLabel("骨骼与关节连接列表")
        scroll.documentView=table;scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
        scroll.drawsBackground=false;scroll.borderType = .noBorder;scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets=false;scroll.contentInsets=NSEdgeInsetsZero
        scroll.wantsLayer=true;scroll.layer?.cornerRadius=11;scroll.layer?.masksToBounds=true
        addSubview(scroll)
        emptyLabel.frame=R(x:40,y:279,width:330,height:64);emptyLabel.alignment = .center
        emptyLabel.font = .systemFont(ofSize:12);emptyLabel.textColor=boneMuted;addSubview(emptyLabel)
        for field in [detailName,detailID,detailDescription] {
            field.lineBreakMode = .byTruncatingTail;field.isSelectable=true;addSubview(field)
        }
        detailName.frame=R(x:20,y:425,width:278,height:19);detailName.font = .systemFont(ofSize:12,weight:.semibold);detailName.textColor=boneInk
        detailID.frame=R(x:20,y:447,width:370,height:15);detailID.font = .monospacedSystemFont(ofSize:9.5,weight:.regular);detailID.textColor=boneCyan
        detailDescription.frame=R(x:20,y:466,width:370,height:17);detailDescription.font = .systemFont(ofSize:10.5);detailDescription.textColor=boneMuted
        related.compact=true;related.target=self;related.action=#selector(relatedPressed);addSubview(related)
        clear.compact=true;clear.target=self;clear.action=#selector(clearPressed);addSubview(clear)
        rotation.frame=R(x:60,y:509,width:220,height:24);rotation.target=self;rotation.action=#selector(rotationChanged)
        rotation.isContinuous=true;rotation.identifier=NSUserInterfaceItemIdentifier("rotation")
        rotation.setAccessibilityLabel("角色旋转角度");addSubview(rotation)
        angleLabel.frame=R(x:282,y:513,width:48,height:17);angleLabel.alignment = .right
        angleLabel.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium);angleLabel.textColor=boneCyan;addSubview(angleLabel)
        reset.compact=true;reset.target=self;reset.action=#selector(resetPressed);addSubview(reset)
        refreshButtons();rebuildCategories();reload();updateDetail()
    }
    required init?(coder:NSCoder){fatalError()}
    private func refreshButtons() {
        for (i,button) in modeButtons.enumerated() {button.selected=i == mode;button.setAccessibilityValue(i == mode ? "已选择":"未选择")}
        for (i,button) in tabButtons.enumerated() {button.selected=i == tab;button.setAccessibilityValue(i == tab ? "已选择":"未选择")}
        bonePicker.isHidden=tab == 0;countLabel.isHidden=tab != 0
    }
    private var currentConnections:[BoneAtlasConnection] {tab == 2 ? atlas.additionalConnections:atlas.mainConnections}
    private func rebuildCategories() {
        category.removeAllItems();category.addItem(withTitle:tab == 0 ? "全部骨分区":"全部连接分区")
        let values=tab == 0 ? atlas.bones.map(\.region):currentConnections.map(\.region)
        var added=Set<String>()
        for value in values where !added.contains(value) {
            added.insert(value);category.addItem(withTitle:value);category.lastItem?.representedObject=value
        }
    }
    @objc private func modePressed(_ sender:NSButton) {changeMode(sender.tag)}
    private func changeMode(_ value:Int) {mode=max(0,min(2,value));refreshButtons();onMode(mode)}
    @objc private func tabPressed(_ sender:NSButton) {
        guard tab != sender.tag else {return}
        tab=sender.tag;search.stringValue="";rebuildCategories();refreshButtons();clearSelection();reload()
    }
    @objc private func closePressed(){onClose()}
    @objc private func clearPressed(){clearSelection();reload()}
    @objc private func filterPressed(_ sender:NSPopUpButton) {
        if sender === bonePicker {boneFilter=bonePicker.selectedItem?.representedObject as? String}
        clearSelection();reload()
    }
    func controlTextDidChange(_ obj:Notification) {clearSelection();reload()}
    // Escape inside the field editor is a panel dismissal, matching Escape elsewhere.
    func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector)->Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {onClose();return true}
        if selector == #selector(NSResponder.moveDown(_:)),table.numberOfRows>0 {
            window?.makeFirstResponder(table);table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false);return true
        }
        return false
    }
    private func reload() {
        let region=category.selectedItem?.representedObject as? String
        let query=search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        filteredBones=atlas.bones.filter {bone in
            (region == nil || bone.region == region) && atlas.matches(query,in:[bone.name,bone.id,bone.region])
        }
        filteredJoints=currentConnections.filter {joint in
            (region == nil || joint.region == region) && (boneFilter == nil || atlas.highlightIDs(joint).contains(boneFilter!)) &&
            atlas.matches(query,in:[joint.name,joint.id,joint.a,joint.b,joint.type,joint.group,joint.region,atlas.names[joint.a] ?? "",atlas.names[joint.b] ?? ""])
        }
        updating=true;table.reloadData()
        let index=tab == 0 ? filteredBones.firstIndex{$0.id == selectedBone}:filteredJoints.firstIndex{$0.id == selectedJoint}
        if let index=index {table.selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false)} else {table.deselectAll(nil)}
        updating=false
        let count=tab == 0 ? filteredBones.count:filteredJoints.count
        let total=tab == 0 ? atlas.bones.count:currentConnections.count
        countLabel.stringValue="\(count) / \(total) 块骨"
        emptyLabel.isHidden=count>0
        emptyLabel.stringValue=total == 0 ? "暂无可用的\(tab == 0 ? "骨骼":"连接")数据\n请检查应用内 Atlas 资源。":"没有匹配项\n试试中文名称、骨 ID，或调整分区。"
        scroll.contentView.scroll(to:.zero);scroll.reflectScrolledClipView(scroll.contentView)
        needsDisplay=true
    }
    private func clearSelection() {
        selectedBone=nil;selectedJoint=nil;updating=true;table.deselectAll(nil);updating=false
        onSelect([]);updateDetail()
    }
    @objc private func relatedPressed() {
        guard let id=selectedBone else {return}
        boneFilter=id;tab=1;search.stringValue="";rebuildCategories()
        if let index=bonePicker.itemArray.firstIndex(where:{$0.representedObject as? String == id}) {bonePicker.selectItem(at:index)}
        refreshButtons();clearSelection();reload()
    }
    @objc private func rotationChanged() {
        let degrees=max(-180,min(180,rotation.doubleValue.isFinite ? rotation.doubleValue:0))
        rotation.doubleValue=degrees;angleLabel.stringValue=String(format:"%.0f°",degrees)
        onRotate(Float(degrees * Double.pi/180))
    }
    @objc private func resetPressed() {rotation.doubleValue=0;rotationChanged()}
    func begin() {changeMode(1);rotation.doubleValue=0;rotationChanged()}
    func end() {clearSelection();rotation.doubleValue=0;rotationChanged();changeMode(0)}
    func numberOfRows(in tableView:NSTableView)->Int {tab == 0 ? filteredBones.count:filteredJoints.count}
    func tableView(_ tableView:NSTableView,rowViewForRow row:Int)->NSTableRowView? {BoneTableRow()}
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView? {
        let id=NSUserInterfaceItemIdentifier("boneRecord")
        let cell=(tableView.makeView(withIdentifier:id,owner:self) as? BoneRowCell) ?? BoneRowCell(frame:.zero)
        cell.identifier=id
        if tab == 0,filteredBones.indices.contains(row) {
            let bone=filteredBones[row];cell.nameField.stringValue=bone.name;cell.idField.stringValue=bone.id;cell.tagField.stringValue=bone.region
            cell.toolTip="\(bone.name) · \(bone.id) · \(bone.region)"
        } else if tab != 0,filteredJoints.indices.contains(row) {
            let joint=filteredJoints[row];cell.nameField.stringValue=joint.name;cell.idField.stringValue=joint.id
            cell.tagField.stringValue=joint.kind == "fixed" ? "固定连接":joint.kind == "limited" ? "微动连接":"关节连接"
            cell.toolTip="\(joint.name)\n\(joint.id)\n\(atlas.names[joint.a] ?? joint.a) ↔ \(atlas.names[joint.b] ?? joint.b)\n\(joint.type)\(joint.group.isEmpty ? "":" · "+joint.group)"
        }
        cell.setAccessibilityLabel(cell.toolTip);return cell
    }
    func tableViewSelectionDidChange(_ notification:Notification) {
        guard !updating else {return}
        let row=table.selectedRow
        var ids:[String]=[]
        if tab == 0,filteredBones.indices.contains(row) {selectedBone=filteredBones[row].id;selectedJoint=nil;ids=[filteredBones[row].id]}
        else if tab != 0,filteredJoints.indices.contains(row) {selectedJoint=filteredJoints[row].id;selectedBone=nil;ids=atlas.highlightIDs(filteredJoints[row])}
        else {selectedBone=nil;selectedJoint=nil}
        if !ids.isEmpty && mode == 0 {changeMode(1)}
        onSelect(ids);updateDetail()
    }
    private func updateDetail() {
        detailDescription.textColor=boneMuted
        related.isHidden=selectedBone == nil
        detailName.frame.size.width=selectedBone == nil ? 370:278
        clear.isEnabled=selectedBone != nil || selectedJoint != nil;clear.needsDisplay=true
        if let id=selectedBone,let bone=atlas.bones.first(where:{$0.id == id}) {
            detailName.stringValue=bone.name;detailName.toolTip=nil;detailID.stringValue=id
            let count=atlas.connections.filter{atlas.highlightIDs($0).contains(id)}.count
            detailDescription.stringValue="\(bone.region) · \(count) 条相关连接记录"
        } else if let id=selectedJoint,let joint=atlas.connections.first(where:{$0.id == id}) {
            detailName.stringValue=joint.name;detailID.stringValue=id
            detailDescription.stringValue="\(atlas.names[joint.a] ?? joint.a) ↔ \(atlas.names[joint.b] ?? joint.b)"
            detailName.toolTip="\(joint.type)\(joint.group.isEmpty ? "":" · "+joint.group)"
            if atlas.boneID(for:joint.a) == nil || atlas.boneID(for:joint.b) == nil {
                detailDescription.stringValue += " · 部分端点不可高亮"
                detailDescription.textColor=boneRose
            }
        } else {
            detailName.stringValue=tab == 0 ? "选择一块骨头":"选择一条连接"
            detailID.stringValue=tab == 0 ? "BONE ATLAS":"ANATOMICAL CONNECTIONS"
            detailDescription.stringValue=tab == 0 ? "点击列表，在星芽身上查看位置。":"连接两端将同时高亮；软骨映射到所属骨。"
            detailName.toolTip=nil
        }
        detailDescription.toolTip=detailDescription.stringValue
        detailID.toolTip=detailID.stringValue
    }
    override func draw(_ dirtyRect:R) {
        let outline=NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),xRadius:20,yRadius:20)
        NSGraphicsContext.saveGraphicsState();outline.addClip()
        NSGradient(colors:[rgb(0x241e35),rgb(0x14121f),rgb(0x181422)])?.draw(in:bounds,angle:70)
        NSGraphicsContext.restoreGraphicsState();rgb(0x514461).setStroke();outline.lineWidth=1;outline.stroke()
        boneRound(R(x:19,y:20,width:29,height:29),11,rgb(0x45334e))
        let symbol=NSBezierPath();symbol.move(to:P(x:27,y:29));symbol.line(to:P(x:39,y:41));boneRose.setStroke();symbol.lineWidth=4;symbol.lineCapStyle = .round;symbol.stroke()
        for point in [P(x:26,y:27),P(x:29,y:25),P(x:37,y:43),P(x:41,y:40)] {
            boneRose.setFill();NSBezierPath(ovalIn:R(x:point.x-2,y:point.y-2,width:4,height:4)).fill()
        }
        boneText("骨骼与关节",R(x:59,y:16,width:295,height:26),19,boneInk,.semibold)
        let connectionSummary=atlas.hasCompleteGrouping ? "\(atlas.mainGroupCount) 组骨间关节":"\(atlas.mainConnections.count) 条骨间关系"
        boneText("\(atlas.bones.count) 块骨 · \(connectionSummary)",R(x:60,y:42,width:293,height:15),10.5,boneMuted)
        boneRound(R(x:18,y:212,width:374,height:201),11,rgb(0x0d0d18,0.6),rgb(0x817291,0.24))
        boneRound(R(x:18,y:418,width:374,height:70),10,rgb(0xb89acb,0.035),rgb(0xb3a0c5,0.10))
        boneText("视角",R(x:20,y:514,width:35,height:17),11,boneMuted,.medium)
        boneText("−180°",R(x:64,y:493,width:62,height:13),9,boneDim)
        boneText("180°",R(x:229,y:493,width:47,height:13),9,boneDim,.regular,.right)
        let summary=tab == 0 ? "\(filteredBones.count) / \(atlas.bones.count) 块骨 · 恒牙 \(atlas.teethCount) 枚另计":tab == 1 ? "\(filteredJoints.count) / \(currentConnections.count) 条骨间关系 · 分组不等于独立自由度":"\(filteredJoints.count) / \(currentConnections.count) 条附属连接 · 牙槽、软骨等"
        let note=atlas.unavailable.isEmpty ? summary:"部分数据未载入 · 已显示可用记录"
        boneText(note,R(x:20,y:545,width:370,height:14),9.5,atlas.unavailable.isEmpty ? boneDim:boneRose)
    }
}

private final class BoneWindow:NSPanel {
    var onDismiss:()->Void={}
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
    override func cancelOperation(_ sender:Any?){onDismiss()}
    override func close(){onDismiss()}
}

final class BonePanel {
    var select:([String])->Void={_ in}
    var setMode:(Int)->Void={_ in}
    var rotate:(Float)->Void={_ in}
    private var inspector:BoneInspectorView?
    private var window:BoneWindow?
    var visible:Bool {window?.isVisible == true}
    func show(near anchor:NSRect) {
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.show(near:anchor)};return}
        let w:BoneWindow
        if let existing=window {w=existing}
        else {
            let atlas=BoneAtlasStore(url:Bundle.main.resourceURL?.appendingPathComponent("Atlas",isDirectory:true))
            let view=BoneInspectorView(atlas:atlas)
            view.onSelect={ [weak self] in self?.select($0) };view.onMode={ [weak self] in self?.setMode($0) }
            view.onRotate={ [weak self] in self?.rotate($0) };view.onClose={ [weak self] in self?.hide() }
            w=BoneWindow(contentRect:R(origin:.zero,size:BoneInspectorView.size),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            w.contentView=view;w.title="骨骼与关节 · 星芽";w.isReleasedWhenClosed=false;w.hidesOnDeactivate=false
            w.isOpaque=false;w.backgroundColor = .clear;w.hasShadow=true;w.level = .floating
            w.isMovableByWindowBackground=true;w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            w.appearance=NSAppearance(named:.darkAqua);w.onDismiss={ [weak self] in self?.hide() }
            inspector=view;window=w
        }
        if !visible {inspector?.begin()}
        let screen=NSScreen.screens.first{$0.frame.contains(P(x:anchor.midX,y:anchor.midY))} ?? NSScreen.main
        if let area=screen?.visibleFrame {
            let size=w.frame.size,left=anchor.minX-w.frame.width-12,right=anchor.maxX+12
            let x=left>=area.minX+8 ? left:right
            w.setFrameOrigin(P(x:max(area.minX+8,min(x,area.maxX-size.width-8)),y:max(area.minY+8,min(anchor.maxY-size.height,area.maxY-size.height-8))))
        }
        w.orderFrontRegardless()
    }
    func hide() {
        if !Thread.isMainThread {DispatchQueue.main.async{[weak self] in self?.hide()};return}
        window?.orderOut(nil);inspector?.end()
    }
}
