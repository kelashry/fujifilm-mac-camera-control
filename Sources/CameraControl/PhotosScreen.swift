import CameraCore
import SwiftUI

/// The camera's photos in a grid. Click to choose, then copy them to the folder shown at the bottom.
struct PhotosScreen: View {
    @ObservedObject var model: Model
    @ObservedObject var album: Album

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text(album.ids.count == 1 ? "1 photo on the camera" : "\(album.ids.count) photos on the camera")
                    .font(.system(size: 20, weight: .semibold))
                if album.looking {
                    ProgressView().controlSize(.small)
                    Text("Loading previews").font(.system(size: 13)).foregroundStyle(Color.quiet)
                }
                Spacer()
                SmallButton("Select all") { album.chooseAll() }.disabled(album.ids.isEmpty || album.copying != nil)
                SmallButton("Clear") { album.chosen = [] }.disabled(album.chosen.isEmpty || album.copying != nil)
            }.padding(.horizontal, 20).padding(.vertical, 12)
            if album.ids.isEmpty {
                Text("The camera didn't list any photos.").font(.system(size: 14)).foregroundStyle(Color.quiet)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 12)], spacing: 12) {
                        ForEach(album.ids, id: \.self) { id in
                            Tile(album: album, id: id).onAppear { album.appeared(id) }.onDisappear { album.disappeared(id) }
                        }
                    }.padding(.horizontal, 20).padding(.bottom, 16)
                }
            }
            bar
        }
    }

    private var bar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill").foregroundStyle(Color.quiet)
                    Text(album.folderName).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                }.help(album.folder.path).accessibilityLabel("Saving to \(album.folderName)")
                HStack(spacing: 14) {
                    TextLink("Change folder") { album.chooseFolder() }.disabled(album.copying != nil)
                    TextLink("Open folder") { album.openFolder() }
                }
            }
            Spacer(minLength: 8)
            if let c = album.copying {
                VStack(alignment: .trailing, spacing: 5) {
                    Text("Downloading \(c.number) of \(c.count)").font(.system(size: 13)).monospacedDigit()
                    ProgressView(value: (Double(c.number - 1) + c.fraction) / Double(c.count)).frame(width: 220).tint(.sharp)
                }
                BigButton("Stop") { album.stop() }
            } else {
                if let p = album.problem ?? model.problem {
                    Text(p).foregroundStyle(Color.warning).font(.system(size: 13)).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 360, alignment: .trailing)
                } else if let r = album.result {
                    Label(r, systemImage: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(Color.sharp)
                }
                BigButton(label, prominent: true) { album.copyChosen() }.disabled(album.chosen.isEmpty)
            }
        }
        .padding(.horizontal, 20).frame(height: 76).background(Color.panel)
    }

    private var label: String {
        switch album.chosen.count {
        case 0: return "Download"
        case 1: return "Download 1 photo"
        case let n: return "Download \(n) photos"
        }
    }
}

private struct Tile: View {
    @ObservedObject var album: Album
    let id: UInt32
    var body: some View {
        let on = album.chosen.contains(id), name = album.names[id] ?? "Photo"
        Button {
            album.toggle(id)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    Color.panel
                    if let s = album.small[id] {
                        Image(s.image, scale: 1, orientation: .init(exif: s.orientation), label: Text(name)).resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "photo").font(.system(size: 22)).foregroundStyle(Color.edge)
                    }
                }
                .aspectRatio(1.5, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Color.white : .clear, lineWidth: 3) }
                .overlay(alignment: .topTrailing) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 18, weight: .medium))
                        .foregroundStyle(on ? Color.black : .white, .white).shadow(color: .black.opacity(0.6), radius: 2).padding(
                            7)
                }
                HStack(spacing: 5) {
                    Text(album.names[id] ?? " ").font(.system(size: 12)).foregroundStyle(Color.quiet).lineLimit(1)
                    Spacer(minLength: 0)
                    if album.saved[id] != nil {
                        Label("Saved", systemImage: "checkmark").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.sharp).fixedSize()
                    }
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(Pressable()).disabled(album.copying != nil)
        .accessibilityLabel(name + (album.saved[id] != nil ? ", on this Mac" : "")).accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension Image.Orientation {
    init(exif: Int) {
        self =
            [2: .upMirrored, 3: .down, 4: .downMirrored, 5: .leftMirrored, 6: .right, 7: .rightMirrored, 8: .left][exif] ?? .up
    }
}
