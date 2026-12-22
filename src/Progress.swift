import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct ColorChoice: View {
    let title: String
    @Binding var value: String
    @Environment(Store.self) var store
    func dot(_ name: String) -> some View {
        Circle().fill(name == "Accent" ? store.accent : Palette.color(name))
            .frame(width: 23, height: 23).overlay(Circle().stroke(.white.opacity(0.3)))
    }
    var body: some View {
        NavigationLink {
            List((title == "Accent" ? [] : ["Accent"]) + Palette.colors.map { $0.0 }, id: \.self) { name in
                Button {
                    value = name
                } label: {
                    HStack {
                        dot(name)
                        Text(name).foregroundStyle(.primary)
                        Spacer()
                        if value == name { Image(systemName: "checkmark") }
                    }.frame(minHeight: 40).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(value == name ? .isSelected : [])
            }.navigationTitle(title)
        } label: {
            HStack {
                Text(title)
                Spacer()
                dot(value)
                Text(value).foregroundStyle(.secondary)
            }
        }
    }
}
struct ProgressRail: View {
    @Environment(Store.self) var store
    let fraction: Double
    var marks: [Double] = []
    var seek: (Double) -> Void
    @State private var drag: Double?
    var body: some View {
        let b = store.prefs.bar
        let played = b.played == "Accent" ? store.accent : Palette.color(b.played)
        let track = b.track == "Accent" ? store.accent : Palette.color(b.track)
        let p = max(0, min(1, drag ?? fraction))
        GeometryReader { g in
            let w = max(1, g.size.width - b.size)
            ZStack(alignment: .leading) {
                Capsule().fill(track).frame(width: w, height: b.thickness)
                Capsule().fill(played).frame(width: w * p, height: b.thickness)
                ForEach(marks.indices, id: \.self) { index in
                    Rectangle().fill(.black.opacity(0.75)).frame(width: 2, height: b.thickness).offset(
                        x: marks[index] * w)
                }
                Group {
                    if b.icon == "Custom", let image = store.custom {
                        Image(uiImage: image).resizable()
                    } else if let icon = Scrubbers.images[b.icon] {
                        Image(uiImage: icon).renderingMode(.template).resizable().foregroundStyle(played)
                    } else {
                        Circle().fill(played).overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                }.scaledToFit().frame(width: b.size, height: b.size).shadow(radius: 3).offset(x: p * w - b.size / 2)
            }.offset(x: b.size / 2).frame(maxHeight: .infinity).contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged {
                        drag = max(0, min(1, ($0.location.x - b.size / 2) / w))
                    }.onEnded { _ in
                        if let drag { seek(drag) }
                        drag = nil
                    })
        }.frame(height: max(44, b.size))
            .accessibilityElement().accessibilityLabel("Playback position").accessibilityValue(p.formatted(.percent))
            .accessibilityAdjustableAction { direction in
                seek(min(1, max(0, p + (direction == .increment ? 0.05 : -0.05))))
            }
    }
}
struct BarSettings: View {
    @Environment(Store.self) var store
    @State private var progress = 0.43
    @State private var importing = false
    @State private var candidate: UIImage?
    @State private var error: String?
    var body: some View {
        @Bindable var model = store
        let bar = $model.profile.preferences.bar
        VStack {
            ProgressRail(fraction: progress) { progress = $0 }.padding().background(
                .thinMaterial, in: RoundedRectangle(cornerRadius: 20)
            ).padding(.horizontal)
            Form {
                Section("Player") {
                    ColorChoice(title: "Played", value: bar.played)
                    ColorChoice(title: "Unplayed", value: bar.track)
                    Text("Thickness · \(Int(store.prefs.bar.thickness)) pt")
                    Slider(value: bar.thickness, in: 2...16, step: 1).accessibilityLabel("Thickness")
                    Text("Icon · \(Int(store.prefs.bar.size)) pt")
                    Slider(value: bar.size, in: 14...60, step: 2).accessibilityLabel("Icon size")
                    Picker("Scrubber", selection: bar.icon) {
                        ForEach(
                            ["Circle"] + Scrubbers.images.keys.sorted() + (store.custom == nil ? [] : ["Custom"]),
                            id: \.self
                        ) { Text($0) }
                    }
                }
                Section {
                    Button("Import PNG from Files") { importing = true }
                    if store.custom != nil {
                        Button("Remove custom image", role: .destructive) {
                            do { try store.setIcon(nil) } catch { self.error = error.localizedDescription }
                        }
                    }
                    Button("Restore defaults") { store.prefs.bar = Bar() }
                } footer: {
                    Text("Use a transparent PNG up to 1 MB and 1024 × 1024. Save a photo to Files first if needed.")
                }
            }
        }.navigationTitle("Progress bar").navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.png]) { result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    guard let data = try file.read(upToCount: 1_048_577), data.count <= 1_048_576,
                        let source = CGImageSourceCreateWithData(data as CFData, nil),
                        CGImageSourceGetType(source) as String? == UTType.png.identifier,
                        CGImageSourceGetCount(source) == 1,
                        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                        let w = info[kCGImagePropertyPixelWidth] as? Int,
                        let h = info[kCGImagePropertyPixelHeight] as? Int,
                        (1...1024).contains(w), (1...1024).contains(h),
                        let image = CGImageSourceCreateThumbnailAtIndex(
                            source, 0,
                            [
                                kCGImageSourceCreateThumbnailFromImageAlways: true,
                                kCGImageSourceThumbnailMaxPixelSize: 180,
                            ] as CFDictionary)
                    else {
                        error = "Choose a single PNG up to 1 MB and 1024 × 1024."
                        return
                    }
                    candidate = UIImage(cgImage: image)
                } catch { self.error = error.localizedDescription }
            }
            .sheet(isPresented: Binding(get: { candidate != nil }, set: { if !$0 { candidate = nil } })) {
                if let image = candidate {
                    VStack(spacing: 20) {
                        Image(uiImage: image).resizable().scaledToFit().frame(width: 90, height: 90)
                        Button("Use this image") {
                            do { try store.setIcon(image) } catch { self.error = error.localizedDescription }
                            candidate = nil
                        }.buttonStyle(.bordered)
                        Button("Cancel") { candidate = nil }
                    }.presentationDetents([.medium])
                }
            }
            .alert("Import failed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: {
                Text(error ?? "")
            }
    }
}
