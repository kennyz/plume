import SwiftUI

struct PanelView: View {
    @ObservedObject var state: Composer
    let resize: (CGFloat) -> Void
    @State private var editorHeight: CGFloat = 28
    private let secondary = Color.black.opacity(0.73)
    private let english = Font.custom("AvenirNext-Medium",size:19)
    @Environment(\.accessibilityReduceTransparency) var opaque

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:11) {
                Button(action:state.settings) {
                    HStack(spacing:5) {
                        Image(nsImage:Feather.image).resizable().frame(width:22,height:22)
                        Text("Plume").font(.custom("Palatino-BoldItalic",size:21)).tracking(-0.6)
                    }
                }.help("接口与快捷键设置  ⌘,")
                Spacer()
                if state.needsAccess {
                    Button(action:state.settings) {
                        Label("开启回填",systemImage:"arrow.turn.down.left").foregroundStyle(secondary)
                    }.help("在设置里允许辅助功能，即可定位光标并插入文字")
                }
                Button(action:state.settings) {
                    Image(systemName:"gearshape").font(.system(size:14)).frame(width:22,height:22)
                }.help("接口与快捷键设置  ⌘,")
                Rectangle().fill(.black.opacity(0.15)).frame(width:1,height:14)
                Button(action:state.dismiss) { Image(systemName:"xmark").frame(width:17,height:22) }
                    .help("收起并保留草稿  Esc")
            }.frame(height:24).padding(.top,11)
            ZStack(alignment:.topLeading) {
                if state.text.isEmpty {
                    Text("输入英文").font(.system(size:16)).foregroundStyle(.black.opacity(0.53))
                        .padding(.top,2).allowsHitTesting(false)
                }
                NativeEditor(state:state,height:$editorHeight).frame(height:editorHeight)
            }.padding(.vertical,12)
            if state.phase != .idle || state.provider == nil {
                Rectangle().fill(.black.opacity(0.13)).frame(height:1)
                response.padding(.vertical,10)
            }
            if state.copyError { Text("写入剪贴板失败，请重试。").padding(.bottom,8) }
            HStack(spacing:13) {
                if state.phase == .idle && state.provider != nil {
                    Button { state.tab(); state.focus() } label: {
                        HStack(spacing:5) {
                            key("Tab")
                            Text(state.translating ? "补全并校正" : "校正").fontWeight(.semibold)
                        }
                    }.disabled(state.output == nil)
                }
                HStack(spacing:4) { key("esc"); Text("收起") }
                HStack(spacing:4) { key("⇧"); key("↵"); Text("换行") }
                Spacer()
                Button { state.copy() } label: {
                    HStack(spacing:5) { Text(state.copyLabel).fontWeight(.semibold); key("↵") }
                }.disabled(state.output == nil).opacity(state.output == nil ? 0.48 : 1)
            }.frame(height:39).padding(.horizontal,18).background(.white.opacity(0.25))
                .overlay(alignment:.top) { Rectangle().fill(.white.opacity(0.52)).frame(height:1) }
                .padding(.horizontal,-18)
        }
        .buttonStyle(.plain).font(.system(size:12)).foregroundStyle(.black)
        .padding(.horizontal,18).frame(width:PanelGeometry.width).fixedSize(horizontal:false,vertical:true)
        .background(LinearGradient(colors:[.white.opacity(opaque ? 1 : 0.69),.white.opacity(opaque ? 1 : 0.36),.white.opacity(opaque ? 1 : 0.54)],startPoint:.topLeading,endPoint:.bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius:PanelGeometry.radius,style:.circular))
        .onGeometryChange(for:CGFloat.self) { $0.size.height } action: { height in
            DispatchQueue.main.async { resize(ceil(height)) }
        }
        .environment(\.colorScheme,.light)
    }

    @ViewBuilder var response: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:6) {
                if state.phase == .waiting { ProgressView().controlSize(.small).scaleEffect(0.8) }
                else { Image(systemName:state.offering ? (state.translating ? "character.bubble" : "pencil.line") : "text.bubble") }
                Text(state.status).fontWeight(.medium).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:6)
                if state.provider == nil { primary("设置 API",action:state.settings) }
                else if case .failed = state.phase {
                    Button("设置",action:state.settings)
                    Button("Tab 重试") { state.tab(); state.focus() }.fontWeight(.semibold)
                } else if (state.offering || state.phase == .accepted) && state.result?.reason.isEmpty == false {
                    Button {
                        state.expanded.toggle(); state.focus()
                    } label: {
                        HStack(spacing:4) {
                            Text(state.expanded ? "收起讲解" : "查看讲解")
                            Image(systemName:state.expanded ? "chevron.up" : "chevron.down").font(.system(size:9))
                        }.foregroundStyle(secondary)
                    }
                }
            }.frame(minHeight:20)
            if state.offering, let result = state.result {
                let suggestion = highlighted(result.english).font(english).textSelection(.enabled)
                    .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
                let measured = (result.english as NSString).boundingRect(
                    with: NSSize(width:475,height:CGFloat.greatestFiniteMagnitude),
                    options:[.usesLineFragmentOrigin,.usesFontLeading],
                    attributes:[.font:NSFont(name:"AvenirNext-Medium",size:19) ?? NSFont.systemFont(ofSize:19)])
                if measured.height > 138 {
                    ScrollView { suggestion }.frame(height:150)
                } else { suggestion }
            }
            if state.result != nil {
                HStack(spacing:9) {
                    if !state.translating, let zh = state.result?.chinese, !zh.isEmpty {
                        Text(zh).foregroundStyle(secondary).font(.system(size:13)).lineLimit(3).help(zh).textSelection(.enabled)
                    }
                    Spacer(minLength:0)
                    if state.offering {
                        Button("忽略",action:state.ignore)
                            .padding(.horizontal,5).fixedSize()
                        primary("接受",shortcut:true,action:state.accept)
                    } else if state.phase == .ignored || state.phase == .accepted {
                        Button(state.phase == .ignored ? "恢复建议" : "撤销",action:state.undo)
                            .padding(.horizontal,10).frame(height:27).background(.white.opacity(0.45),in:RoundedRectangle(cornerRadius:7)).fixedSize()
                    }
                }
            }
            if state.expanded, let reason = state.result?.reason {
                Text(reason).lineLimit(5).help(reason).frame(maxWidth:.infinity,alignment:.leading).padding(9)
                    .background(.white.opacity(0.4),in:RoundedRectangle(cornerRadius:7))
            }
        }
    }
    private func key(_ value: String) -> some View {
        Text(value).font(.system(size:11)).padding(.horizontal,4).frame(minWidth:18,minHeight:18)
            .background(.white.opacity(0.45),in:RoundedRectangle(cornerRadius:4))
            .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(.white.opacity(0.7)))
    }
    private func primary(_ title:String,shortcut:Bool = false,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:7) {
                Text(title).fontWeight(.medium)
                if shortcut { Text("Tab").padding(.horizontal,3).overlay(RoundedRectangle(cornerRadius:4).stroke(.white.opacity(0.35))) }
            }.foregroundStyle(.white).padding(.horizontal,10).frame(height:29)
                .background(Color(white:0.095),in:RoundedRectangle(cornerRadius:7))
        }.fixedSize()
    }
    private func highlighted(_ value: String) -> Text {
        if (state.translating && !state.mixed) || value.count > 1800 { return Text(value) }
        let before = state.text.split(whereSeparator: { $0.isWhitespace })
        let after = value.split(whereSeparator: { $0.isWhitespace })
        var inserted = Set<Int>()
        for change in after.difference(from:before) {
            if case .insert(let i,_,_) = change { inserted.insert(i) }
        }
        var cursor = value.startIndex
        var content = AttributedString()
        for (i,word) in after.enumerated() {
            content += AttributedString(String(value[cursor..<word.startIndex]))
            var run = AttributedString(String(word))
            if inserted.contains(i) {
                run.underlineStyle = .single
                run.backgroundColor = Color.white.opacity(0.56)
                run.font = Font.custom("AvenirNext-DemiBold",size:19)
            }
            content += run; cursor = word.endIndex
        }
        content += AttributedString(String(value[cursor...]))
        return Text(content)
    }
}
