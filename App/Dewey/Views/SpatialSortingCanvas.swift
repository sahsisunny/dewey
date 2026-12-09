import Core
import SwiftUI

struct SpatialCategoryGroup: Identifiable {
    let id: String
    let name: String
    let items: [SuggestedOperation]
    let notSureCount: Int
    let isMediaSide: Bool
    let isPrivate: Bool

    var totalCount: Int { items.count + notSureCount }
}

struct SpatialSortingCanvas: View {
    let folderName: String
    let readyItems: [SuggestedOperation]
    let notSureItems: [NotSureItem]
    let duplicateCount: Int
    let isAnimatingSort: Bool
    let isScanning: Bool
    let onSelectCategory: (String) -> Void
    let onSelectOperation: (UUID) -> Void
    let onOpenCleanUp: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var floatPhase: Bool = false
    @State private var trailProgress: CGFloat = 0

    private static let mediaCategories: Set<String> = [
        "Screenshots", "Photos", "Recordings", "Audio", "Video"
    ]

    private var groups: [SpatialCategoryGroup] {
        var readyByCat: [String: [SuggestedOperation]] = [:]
        var notSureByCat: [String: Int] = [:]

        for op in readyItems {
            let cat = categoryLabel(from: op.destinationFolderName)
            readyByCat[cat, default: []].append(op)
        }
        for item in notSureItems {
            let cat = item.isSensitive ? "Private" : categoryLabel(from: item.operation.destinationFolderName)
            notSureByCat[cat, default: 0] += 1
        }

        let allCats = Set(readyByCat.keys).union(notSureByCat.keys)
        return allCats.map { cat in
            SpatialCategoryGroup(
                id: cat,
                name: cat,
                items: readyByCat[cat] ?? [],
                notSureCount: notSureByCat[cat] ?? 0,
                isMediaSide: Self.mediaCategories.contains(cat),
                isPrivate: cat == "Private"
            )
        }
        .sorted { $0.totalCount > $1.totalCount }
    }

    private var leftColumnGroups: [SpatialCategoryGroup] {
        let media = groups.filter(\.isMediaSide)
        if !media.isEmpty { return media }
        return Array(groups.prefix(max(1, groups.count / 2)))
    }

    private var rightColumnGroups: [SpatialCategoryGroup] {
        let leftIDs = Set(leftColumnGroups.map(\.id))
        return groups.filter { !leftIDs.contains($0.id) }
    }

    private var totalWaitingCount: Int {
        readyItems.count + notSureItems.count
    }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 20) {
                // Left Column: Photos & Media
                VStack(alignment: .leading, spacing: 12) {
                    Text("Photos & Media")
                        .font(.system(.subheadline, design: .serif).weight(.medium))
                        .foregroundStyle(DeweyTheme.terracotta)
                        .padding(.horizontal, 4)

                    if leftColumnGroups.isEmpty {
                        emptyColumnPlaceholder("Media & screenshots appear here")
                    } else {
                        ForEach(leftColumnGroups) { group in
                            categoryFolderCard(group)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)

                // Center Hero: Floating File Pile + Motion Paths + Duplicates
                VStack(spacing: 18) {
                    centerFileCluster
                        .padding(.top, 12)

                    if duplicateCount > 0 {
                        Button(action: onOpenCleanUp) {
                            HStack(spacing: 10) {
                                Image(systemName: "doc.on.doc.fill")
                                    .foregroundStyle(DeweyTheme.terracotta)
                                Text("Duplicates")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(DeweyTheme.primaryText)
                                Spacer()
                                Text("\(duplicateCount)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(DeweyTheme.terracotta.opacity(0.16), in: Capsule())
                                    .foregroundStyle(DeweyTheme.terracotta)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(width: 240)
                            .botanicalCard(accent: DeweyTheme.terracotta, cornerRadius: 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(width: 280)

                // Right Column: Documents & Finance
                VStack(alignment: .leading, spacing: 12) {
                    Text("Documents & Finance")
                        .font(.system(.subheadline, design: .serif).weight(.medium))
                        .foregroundStyle(DeweyTheme.forestSage)
                        .padding(.horizontal, 4)

                    if rightColumnGroups.isEmpty {
                        emptyColumnPlaceholder("Invoices, PDFs & docs appear here")
                    } else {
                        ForEach(rightColumnGroups) { group in
                            categoryFolderCard(group)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(20)
        }
        .background(DeweyTheme.canvasBackground)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                floatPhase = true
            }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                trailProgress = 1
            }
        }
    }

    private var centerFileCluster: some View {
        VStack(spacing: 12) {
            ZStack {
                // Soft ambient botanical glow (no hard circle edge)
                Ellipse()
                    .fill(
                        RadialGradient(
                            colors: [
                                DeweyTheme.softSage.opacity(isAnimatingSort ? 0.30 : 0.16),
                                DeweyTheme.warmSand.opacity(0.10),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 10,
                            endRadius: 155
                        )
                    )
                    .frame(width: 310, height: 240)
                    .blur(radius: 18)
                    .scaleEffect(floatPhase ? 1.05 : 0.96)

                // Curved trajectory arcs toward left (Photos & Media) & right (Documents & Finance)
                CurvedSortTrails()
                    .trim(from: 0, to: isAnimatingSort ? 1.0 : (0.35 + trailProgress * 0.45))
                    .stroke(
                        LinearGradient(
                            colors: [DeweyTheme.terracotta.opacity(0.55), DeweyTheme.forestSage.opacity(0.55)],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: isAnimatingSort ? 2.2 : 1.5, lineCap: .round, dash: [5, 4])
                    )
                    .frame(width: 320, height: 160)

                // Floating cluster of miniature file thumbnails that fly outward to left/right cards on Sort
                let previewSlice = Array((readyItems.prefix(10)) + notSureItems.prefix(4).map(\.operation))
                ForEach(Array(previewSlice.enumerated()), id: \.element.id) { index, op in
                    miniFloatingThumbnail(op: op, index: index, total: previewSlice.count)
                        .onTapGesture {
                            onSelectOperation(op.id)
                        }
                }
            }
            .frame(height: 225)

            VStack(spacing: 4) {
                Text(isAnimatingSort ? "Filing into folders…" : "\(totalWaitingCount) waiting to file")
                    .font(.system(.callout, design: .serif).weight(.medium))
                    .foregroundStyle(DeweyTheme.primaryText)
                    .contentTransition(.numericText())

                if isScanning {
                    Text("Reading contents locally…")
                        .font(.caption)
                        .foregroundStyle(DeweyTheme.forestSage)
                }
            }
        }
    }

    private func miniFloatingThumbnail(op: SuggestedOperation, index: Int, total: Int) -> some View {
        let angle = (Double(index) / Double(max(1, total))) * (.pi * 2)
        let isMedia = Self.mediaCategories.contains(categoryLabel(from: op.destinationFolderName))
        let targetX: Double = isMedia ? -250 : 250
        let targetY: Double = Double((index % 4) - 1) * 42.0

        let restX = cos(angle) * 62.0
        let restY = sin(angle) * 46.0
        let driftY = floatPhase ? (index.isMultiple(of: 2) ? -4.0 : 4.0) : 0.0
        let rotation = Angle.degrees(isAnimatingSort ? 0 : Double((index % 5) - 2) * 5.5)

        return VStack(spacing: 3) {
            Image(systemName: symbolForFile(op.oldName))
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isMedia ? DeweyTheme.terracotta : DeweyTheme.forestSage)
            Text(op.oldName)
                .font(.system(size: 7))
                .foregroundStyle(DeweyTheme.secondaryText)
                .lineLimit(1)
        }
        .padding(6)
        .frame(width: 48, height: 56)
        .background(DeweyTheme.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(DeweyTheme.cardBorder, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 5, y: 2)
        .rotationEffect(rotation)
        .offset(
            x: isAnimatingSort ? targetX : restX,
            y: isAnimatingSort ? targetY : (restY + driftY)
        )
        .scaleEffect(isAnimatingSort ? 0.65 : 1.0)
        .opacity(isAnimatingSort ? 0.0 : 1.0)
        .animation(
            reduceMotion
                ? nil
                : .spring(response: 0.72, dampingFraction: 0.80).delay(Double(index) * 0.035),
            value: isAnimatingSort
        )
    }

    private func categoryFolderCard(_ group: SpatialCategoryGroup) -> some View {
        Button {
            onSelectCategory(group.name)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: group.isPrivate ? "lock.shield.fill" : "folder.fill")
                        .foregroundStyle(group.isPrivate ? DeweyTheme.terracotta : DeweyTheme.forestSage)
                    Text(group.name)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(DeweyTheme.primaryText)
                    Spacer()
                    Text("\(group.totalCount)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(DeweyTheme.secondaryText)
                }

                // Miniature document chips inside the folder card
                HStack(spacing: 6) {
                    let previewOps = Array(group.items.prefix(5))
                    ForEach(previewOps) { op in
                        VStack(spacing: 2) {
                            Image(systemName: symbolForFile(op.newName))
                                .font(.system(size: 11))
                                .foregroundStyle(DeweyTheme.forestSage)
                            Text(op.newName)
                                .font(.system(size: 7))
                                .foregroundStyle(DeweyTheme.secondaryText)
                                .lineLimit(1)
                        }
                        .padding(4)
                        .frame(width: 38, height: 42)
                        .background(DeweyTheme.canvasBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }

                    if group.notSureCount > 0 {
                        Text("+\(group.notSureCount) review")
                            .font(.caption2)
                            .foregroundStyle(DeweyTheme.terracotta)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(12)
            .botanicalCard(accent: group.isPrivate ? DeweyTheme.terracotta : DeweyTheme.forestSage)
            .scaleEffect(isAnimatingSort ? 1.02 : 1.0)
            .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.7), value: isAnimatingSort)
        }
        .buttonStyle(.plain)
    }

    private func emptyColumnPlaceholder(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(DeweyTheme.secondaryText)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .botanicalCard()
    }

    private func categoryLabel(from folderName: String) -> String {
        if folderName == "Private" { return "Private" }
        if folderName.hasPrefix("Organized/") {
            return String(folderName.dropFirst("Organized/".count))
        }
        return folderName
    }

    private func symbolForFile(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.richtext"
        case "png", "jpg", "jpeg", "heic", "webp": return "photo"
        case "mp4", "mov", "m4a", "mp3": return "play.rectangle"
        case "zip", "tar", "gz": return "archivebox"
        case "csv", "xlsx": return "tablecells"
        default: return "doc.text"
        }
    }
}

private struct CurvedSortTrails: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)

        // Leftward arcs
        path.move(to: center)
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY + 24),
            control: CGPoint(x: rect.midX - 70, y: rect.minY + 10)
        )
        path.move(to: center)
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - 24),
            control: CGPoint(x: rect.midX - 70, y: rect.maxY - 10)
        )

        // Rightward arcs
        path.move(to: center)
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + 24),
            control: CGPoint(x: rect.midX + 70, y: rect.minY + 10)
        )
        path.move(to: center)
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY - 24),
            control: CGPoint(x: rect.midX + 70, y: rect.maxY - 10)
        )

        return path
    }
}

