import Cocoa
let root=Bundle.main.bundleURL.deletingLastPathComponent()
let main=root.appendingPathComponent("星芽.app")
let ident="local.xingya.astra.bionic"
let n=Notification.Name("local.xingya.astra.bionic.show-cortex")
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
func fail(_ text:String)->Never {
    let alert=NSAlert()
    alert.messageText="未能打开星芽预览"
    alert.informativeText=text
    alert.runModal()
    exit(1)
}
if let existing=NSRunningApplication.runningApplications(withBundleIdentifier:ident).first(where:{$0.bundleURL?.standardizedFileURL==main.standardizedFileURL}) {
    if existing.isHidden {existing.unhide()}
    DistributedNotificationCenter.default().postNotificationName(n,object:nil,userInfo:nil,deliverImmediately:true)
} else {
    guard Bundle(url:main)?.bundleIdentifier==ident else{fail("请将「打开神经预览」和「星芽」放在同一文件夹。")}
    let options=NSWorkspace.OpenConfiguration()
    options.activates=false
    options.arguments=["--show-cortex"]
    NSWorkspace.shared.openApplication(at:main,configuration:options) { _,err in
        if let err=err {fail(err.localizedDescription)}
        exit(0)
    }
    app.run()
}
