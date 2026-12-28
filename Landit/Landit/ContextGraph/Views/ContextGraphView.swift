import SwiftUI

struct ContextGraphView: View {
    @State private var viewport = CGSize.zero
    @State private var arranged: [GraphNode] = []
    @State private var graph: ContextGraph?
    @State private var isLoading = true
    @State private var error: String?

    // Interaction state
    @State private var scale: CGFloat = 0.55
    @State private var offset: CGPoint = .zero
    @State private var dragStart: CGPoint?
    @State private var zoomStart: CGFloat?
    @State private var selectedNodeId: String?
    @State private var hoveredNodeId: String?

    // Filters
    @State private var visibleTypes: Set<GraphNodeType> = Set(GraphNodeType.allCases)
    @State private var showEdgeLabels = true

    // Export
    @State private var copiedFeedback = false


    private var isGraphEmpty: Bool {
        !isLoading && error == nil && (graph?.nodeCount ?? 0) <= 1
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().background(Color.landitBorder)
            ZStack {
                // With only the user node there is nothing to explore, so the
                // canvas (and its drag/zoom gestures) is replaced outright
                // rather than overlaid.
                if isGraphEmpty {
                    EmptyState(
                        icon: "point.3.connected.trianglepath.dotted",
                        title: "Nothing to Connect Yet",
                        message: "Run discovery to add jobs and companies that link back to your profile.",
                        action: { AppState.shared.selectedSection = .discovery },
                        actionLabel: "Run Discovery"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.landitBg)
                } else {
                    canvas
                }
                if let nodeId = selectedNodeId, let node = arranged.first(where: { $0.id == nodeId }) {
                    detailPopover(node)
                }
            }
            legend
        }
        .background(Color.landitBg)
        .task { await loadGraph() }
        .onChange(of: visibleTypes) { fitToView() }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: LanditSpacing.sm) {
            HStack(spacing: LanditSpacing.sm) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(colors: [.landitBlue, .landitPurple],
                                       startPoint: .leading, endPoint: .trailing)
                    )
                Text("Context Graph")
                    .font(.landitPageTitle)
                    .foregroundStyle(Color.landitTextPrimary)
            }

            if let g = graph {
                Text("\(g.nodeCount) nodes  \(g.edgeCount) edges")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.landitTextTertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.landitCard)
                    .clipShape(Capsule())
            }

            Spacer()

            Button {
                showEdgeLabels.toggle()
            } label: {
                Image(systemName: showEdgeLabels ? "text.badge.checkmark" : "text.badge.xmark")
                    .font(.system(size: 11))
                    .foregroundStyle(showEdgeLabels ? Color.landitBlue : Color.landitTextTertiary)
                    .padding(5)
                    .background(showEdgeLabels ? Color.landitBlue.opacity(0.15) : Color.landitCard)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .help("Show relationship labels when pointing at a connection")

            Button {
                exportNaturalLanguage()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: copiedFeedback ? "checkmark.circle.fill" : "doc.on.clipboard")
                        .font(.system(size: 11))
                    Text(copiedFeedback ? "Copied!" : "Copy Context")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(copiedFeedback ? Color.landitGreen.opacity(0.15) : Color.landitBlue.opacity(0.15))
                .foregroundStyle(copiedFeedback ? Color.landitGreen : Color.landitBlue)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())

            Button {
                exportJSON()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11))
                    Text("Export JSON")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.landitCard)
                .foregroundStyle(Color.landitTextSecondary)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.landitBorder.opacity(0.3), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())

            Button { fitToView() } label: {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextTertiary)
                    .padding(5)
                    .background(Color.landitCard)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .help("Fit graph to view")

            Button { Task { await loadGraph() } } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.landitTextTertiary)
                    .padding(5)
                    .background(Color.landitCard)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .help("Refresh graph")
        }
        .padding(.horizontal, LanditSpacing.lg)
        .padding(.vertical, LanditSpacing.sm)
    }

    private func filterPill(_ type: GraphNodeType) -> some View {
        let isActive = visibleTypes.contains(type)
        let count = graph?.nodes.filter { $0.type == type }.count ?? 0
        guard count > 0 else { return AnyView(EmptyView()) }
        return AnyView(
            Button {
                if isActive { visibleTypes.remove(type) } else { visibleTypes.insert(type) }
            } label: {
                HStack(spacing: 3) {
                    Circle().fill(type.color).frame(width: 6, height: 6)
                    Text("\(type.label)  \(count)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(isActive ? type.color.opacity(0.15) : Color.landitCard)
                .foregroundStyle(isActive ? type.color : Color.landitTextTertiary)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(isActive ? type.color.opacity(0.3) : Color.landitBorder.opacity(0.2), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
            .help(type.label)
        )
    }

    // MARK: - Canvas

    private var canvas: some View {
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)

            Canvas { context, size in
                let tx = center.x + offset.x
                let ty = center.y + offset.y

                // Subtle background grid
                drawDotGrid(context: context, size: size, tx: tx, ty: ty)

                let nodeMap = Dictionary(uniqueKeysWithValues: arranged.map { ($0.id, $0) })

                var labelRects: [CGRect] = []
                // ── Draw edges ──
                for edge in graph?.edges ?? [] {
                    guard let source = nodeMap[edge.sourceId],
                          let target = nodeMap[edge.targetId],
                          visibleTypes.contains(source.type),
                          visibleTypes.contains(target.type) else { continue }

                    let sx = source.position.x * scale + tx
                    let sy = source.position.y * scale + ty
                    let ex = target.position.x * scale + tx
                    let ey = target.position.y * scale + ty

                    let isHighlighted = source.id == hoveredNodeId || target.id == hoveredNodeId
                        || source.id == selectedNodeId || target.id == selectedNodeId

                    let edgeColor = edgeRenderColor(edge.relationship, highlighted: isHighlighted)
                    let lineWidth: CGFloat = isHighlighted ? 2.0 : (edge.weight > 1.0 ? 1.4 : 0.8)

                    var path = Path()
                    path.move(to: CGPoint(x: sx, y: sy))
                    path.addLine(to: CGPoint(x: ex, y: ey))
                    context.stroke(path, with: .color(edgeColor),
                                   style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))

                    // Arrowhead
                    let targetRadius = nodeVisualRadius(target.type) * scale
                    drawArrowhead(context: context, from: CGPoint(x: sx, y: sy),
                                  to: CGPoint(x: ex, y: ey),
                                  nodeRadius: targetRadius + 4, color: edgeColor, lineWidth: lineWidth)

                    // Edge label
                    if showEdgeLabels && isHighlighted && scale > 0.5 {
                        let midX = (sx + ex) / 2
                        let midY = (sy + ey) / 2
                        let labelSize = max(9, min(11, 10 * scale))
                        let text = Text(edge.relationship.label)
                            .font(.system(size: labelSize, weight: .semibold))
                            .foregroundColor(edgeColor.opacity(isHighlighted ? 1 : 0.9))
                        let resolved = context.resolve(text)
                        let textMeasure = resolved.measure(in: CGSize(width: 200, height: 20))
                        // Pill background behind edge label
                        let pillRect = CGRect(x: midX - textMeasure.width / 2 - 4,
                                              y: midY - 8 * scale - textMeasure.height / 2 - 2,
                                              width: textMeasure.width + 8,
                                              height: textMeasure.height + 4)
                        guard !labelRects.contains(where: { $0.intersects(pillRect) }) else { continue }
                        labelRects.append(pillRect)
                        context.fill(RoundedRectangle(cornerRadius: 4).path(in: pillRect),
                                     with: .color(Color.landitBg.opacity(0.85)))
                        context.draw(resolved, at: CGPoint(x: midX, y: midY - 8 * scale))
                    }
                }

                // ── Draw nodes ──
                for node in arranged {
                    guard visibleTypes.contains(node.type) else { continue }

                    let x = node.position.x * scale + tx
                    let y = node.position.y * scale + ty
                    let isSelected = node.id == selectedNodeId
                    let isHovered = node.id == hoveredNodeId

                    if node.type == .user {
                        drawUserNode(context: context, node: node, x: x, y: y,
                                     isSelected: isSelected, isHovered: isHovered)
                    } else {
                        drawStandardNode(context: context, node: node, x: x, y: y,
                                         isSelected: isSelected, isHovered: isHovered)
                    }
                }
            }
            .clipped()
            .onChange(of: geo.size, initial: true) { _, value in
                viewport = value
                fitToView()
            }
            .gesture(magnificationGesture)
            .gesture(panGesture)
            .gesture(tapGesture(center: center))
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    hoveredNodeId = hitTest(point: point, center: center)
                case .ended:
                    hoveredNodeId = nil
                }
            }

            if isLoading {
                VStack(spacing: LanditSpacing.sm) {
                    ProgressView()
                    Text("Building context graph...")
                        .font(.landitCaption)
                        .foregroundStyle(Color.landitTextTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let error {
                VStack(spacing: LanditSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 32))
                        .foregroundStyle(Color.landitRed)
                    Text(error)
                        .font(.landitBody)
                        .foregroundStyle(Color.landitTextSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - Node Drawing

    /// The user node — large avatar-style circle with name below
    private func drawUserNode(context: GraphicsContext, node: GraphNode,
                               x: CGFloat, y: CGFloat,
                               isSelected: Bool, isHovered: Bool) {
        let r: CGFloat = 38 * scale

        // Outer glow
        let pulseR = r * 1.8
        let glowRect = CGRect(x: x - pulseR, y: y - pulseR, width: pulseR * 2, height: pulseR * 2)
        context.fill(Ellipse().path(in: glowRect),
                     with: .color(Color.landitBlue.opacity(0.06)))

        // Second glow ring
        let glow2R = r * 1.4
        let glow2Rect = CGRect(x: x - glow2R, y: y - glow2R, width: glow2R * 2, height: glow2R * 2)
        context.fill(Ellipse().path(in: glow2Rect),
                     with: .color(Color.landitBlue.opacity(0.1)))

        // Main circle — gradient fill
        let mainRect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
        context.fill(Ellipse().path(in: mainRect),
                     with: .color(Color.landitBlue.opacity(0.9)))

        // Inner highlight for depth
        let innerR = r * 0.7
        let innerRect = CGRect(x: x - innerR, y: y - innerR - r * 0.08,
                                width: innerR * 2, height: innerR * 1.4)
        context.fill(Ellipse().path(in: innerRect),
                     with: .color(.white.opacity(0.12)))

        // White border
        context.stroke(Ellipse().path(in: mainRect),
                       with: .color(.white.opacity(0.3)), lineWidth: 2.0)

        // Icon
        let iconSize = r * 0.7
        let icon = Text(Image(systemName: "person.fill"))
            .font(.system(size: iconSize, weight: .medium))
            .foregroundColor(.white)
        let resolvedIcon = context.resolve(icon)
        context.draw(resolvedIcon, at: CGPoint(x: x, y: y))

        guard scale >= 0.45 || isSelected || isHovered else { return }
        let nameText = Text(shortLabel(node.label, size: max(13, 15 * scale)))
            .font(.system(size: max(13, 15 * scale), weight: .bold, design: .rounded))
            .foregroundColor(Color.landitTextPrimary)
        let resolvedName = context.resolve(nameText)
        let nameSize = resolvedName.measure(in: CGSize(width: 300, height: 30))
        let nameY = y + r + nameSize.height / 2 + 6 * scale

        // Frosted pill behind name
        let pillRect = CGRect(x: x - nameSize.width / 2 - 10,
                              y: nameY - nameSize.height / 2 - 4,
                              width: nameSize.width + 20,
                              height: nameSize.height + 8)
        context.fill(RoundedRectangle(cornerRadius: 8).path(in: pillRect), with: .color(Color.landitBg))
        context.fill(RoundedRectangle(cornerRadius: 8).path(in: pillRect),
                     with: .color(Color.landitBlue.opacity(0.25)))
        context.stroke(RoundedRectangle(cornerRadius: 8).path(in: pillRect),
                       with: .color(Color.landitBlue.opacity(0.3)), lineWidth: 0.5)
        context.draw(resolvedName, at: CGPoint(x: x, y: nameY))

        // Role subtitle
        if scale >= 0.8, let role = node.metadata["role"], !role.isEmpty {
            let roleText = Text(shortLabel(role, size: max(9, 10 * scale)))
                .font(.system(size: max(9, 10 * scale), weight: .medium))
                .foregroundColor(Color.landitBlue.opacity(0.8))
            let resolvedRole = context.resolve(roleText)
            context.draw(resolvedRole, at: CGPoint(x: x, y: nameY + nameSize.height / 2 + 13 * scale))
        }
    }

    /// Standard node — icon circle with label card below
    private func drawStandardNode(context: GraphicsContext, node: GraphNode,
                                   x: CGFloat, y: CGFloat,
                                   isSelected: Bool, isHovered: Bool) {
        let r = nodeVisualRadius(node.type) * scale
        let color = node.type.color

        // Selection / hover glow
        if isSelected || isHovered {
            let glowR = r * 2.0
            let glowRect = CGRect(x: x - glowR, y: y - glowR, width: glowR * 2, height: glowR * 2)
            context.fill(Ellipse().path(in: glowRect),
                         with: .color(color.opacity(0.1)))
            let ringR = r + 5 * scale
            let ringRect = CGRect(x: x - ringR, y: y - ringR, width: ringR * 2, height: ringR * 2)
            context.stroke(Ellipse().path(in: ringRect),
                           with: .color(color.opacity(0.5)),
                           style: StrokeStyle(lineWidth: 2, dash: isHovered && !isSelected ? [5, 4] : []))
        }

        // Draw icons locally without sharing employer domains.
        let mainRect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
        // Standard solid fill with depth
        context.fill(Ellipse().path(in: mainRect), with: .color(color.opacity(0.85)))

        // Top highlight arc for 3D
        let highlightR = r * 0.6
        let highlightRect = CGRect(x: x - highlightR, y: y - r + r * 0.1,
                                    width: highlightR * 2, height: highlightR * 1.2)
        context.fill(Ellipse().path(in: highlightRect), with: .color(.white.opacity(0.15)))

        // Border
        context.stroke(Ellipse().path(in: mainRect),
                       with: .color(.white.opacity(0.2)), lineWidth: 1.0)

        let iconSize = min(20, r * 0.8)
        let iconName: String
        switch node.metadata["type"] {
        case "location": iconName = "mappin.circle.fill"
        case "work auth": iconName = "checkmark.shield.fill"
        case "online presence": iconName = "link.circle.fill"
        case "resume": iconName = "doc.richtext.fill"
        case "cover letter", "cover_letter": iconName = "envelope.open.fill"
        default: iconName = node.type.icon
        }
        let icon = Text(Image(systemName: iconName))
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundColor(.white)
        let resolvedIcon = context.resolve(icon)
        context.draw(resolvedIcon, at: CGPoint(x: x, y: y))

        guard scale >= 0.45 || isSelected || isHovered else { return }
        // Badge (job count for companies, score for interviews)
        if node.type == .company, let jobs = node.metadata["jobs"], let count = Int(jobs), count > 1 {
            drawBadge(context: context, x: x + r * 0.65, y: y - r * 0.65,
                      text: "\(count)", color: Color.landitYellow, scale: scale)
        }
        if node.type == .interview, let scoreStr = node.metadata["score"], let score = Int(scoreStr), score > 0 {
            drawBadge(context: context, x: x + r * 0.65, y: y - r * 0.65,
                      text: "\(score)", color: score >= 70 ? Color.landitGreen : Color.landitOrange, scale: scale)
        }

        // ── Label card below the node ──
        let labelFontSize = max(11, min(14, 13 * scale))
        let labelWeight: Font.Weight = (isSelected || isHovered) ? .bold : .semibold
        let labelText = Text(shortLabel(node.label, size: labelFontSize))
            .font(.system(size: labelFontSize, weight: labelWeight, design: .rounded))
            .foregroundColor(Color.landitTextPrimary)
        let resolvedLabel = context.resolve(labelText)
        let labelSize = resolvedLabel.measure(in: CGSize(width: 200, height: 40))
        let labelY = y + r + labelSize.height / 2 + 5 * scale

        // Color-tinted label card
        let cardRect = CGRect(x: x - labelSize.width / 2 - 8,
                              y: labelY - labelSize.height / 2 - 4,
                              width: labelSize.width + 16,
                              height: labelSize.height + 8)
        context.fill(RoundedRectangle(cornerRadius: 6).path(in: cardRect), with: .color(Color.landitBg))
        context.fill(RoundedRectangle(cornerRadius: 6).path(in: cardRect),
                     with: .color(color.opacity(0.2)))
        context.stroke(RoundedRectangle(cornerRadius: 6).path(in: cardRect),
                       with: .color(color.opacity(0.4)), lineWidth: 0.8)
        context.draw(resolvedLabel, at: CGPoint(x: x, y: labelY))

        // Subtitle line (status, type info)
        let subtitle = nodeSubtitle(node)
        if scale >= 0.8, !subtitle.isEmpty {
            let subText = Text(shortLabel(subtitle, size: max(8, 9 * scale)))
                .font(.system(size: max(8, 9 * scale), weight: .medium))
                .foregroundColor(color.opacity(0.7))
            let resolvedSub = context.resolve(subText)
            let subY = labelY + labelSize.height / 2 + 13 * scale
            context.draw(resolvedSub, at: CGPoint(x: x, y: subY))
        }
    }

    private func shortLabel(_ text: String, size: CGFloat) -> String {
        let oneLine = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let maxWidth = max(32, GraphLayout.width * scale - 38)
        let font = NSFont.systemFont(ofSize: size, weight: .bold)
        func fits(_ value: String) -> Bool {
            (value as NSString).size(withAttributes: [.font: font]).width <= maxWidth
        }
        if fits(oneLine) { return oneLine }
        var prefix = String(oneLine.prefix(48))
        while !prefix.isEmpty && !fits(prefix + "…") { prefix.removeLast() }
        return prefix + "…"
    }

    private func drawBadge(context: GraphicsContext, x: CGFloat, y: CGFloat,
                            text: String, color: Color, scale: CGFloat) {
        let badgeR = max(8, 10 * scale)
        let badgeRect = CGRect(x: x - badgeR, y: y - badgeR, width: badgeR * 2, height: badgeR * 2)
        context.fill(Ellipse().path(in: badgeRect), with: .color(color))
        context.stroke(Ellipse().path(in: badgeRect), with: .color(.white.opacity(0.4)), lineWidth: 1)
        let badgeText = Text(text)
            .font(.system(size: max(8, 9 * scale), weight: .black, design: .rounded))
            .foregroundColor(.black.opacity(0.85))
        context.draw(context.resolve(badgeText), at: CGPoint(x: x, y: y))
    }

    private func nodeSubtitle(_ node: GraphNode) -> String {
        switch node.type {
        case .company:
            let status = node.metadata["status"] ?? ""
            let jobs = node.metadata["jobs"] ?? ""
            if !status.isEmpty { return status }
            if !jobs.isEmpty { return jobs == "1" ? "1 job" : "\(jobs) jobs" }
            return ""
        case .interview:
            let score = node.metadata["avg score"] ?? ""
            let time = node.metadata["total time"] ?? ""
            if !score.isEmpty && !time.isEmpty { return "avg \(score) · \(time)" }
            if !score.isEmpty { return "avg score: \(score)" }
            return node.metadata["difficulty"] ?? ""
        case .contact:
            return node.metadata["role"] ?? ""
        case .role:
            return "target"
        case .application:
            return node.metadata["total"] ?? ""
        case .skill:
            switch node.metadata["type"] {
            case "location": return "based here"
            case "work auth": return "authorization"
            case "online presence": return "\(node.metadata["profiles"] ?? "") profiles"
            case "primary": return "primary skill"
            case "secondary": return "secondary skill"
            default: return ""
            }
        default:
            return ""
        }
    }

    /// Visual radius for each node type — used for rendering and hit-testing
    private func nodeVisualRadius(_ type: GraphNodeType) -> CGFloat {
        switch type {
        case .user: return 38
        case .offer: return 22
        case .company: return 20
        case .role: return 18
        case .contact: return 18
        case .interview: return 16
        case .application: return 16
        case .skill: return 15
        }
    }

    // MARK: - Canvas Drawing Helpers

    private func drawDotGrid(context: GraphicsContext, size: CGSize, tx: CGFloat, ty: CGFloat) {
        let spacing: CGFloat = 40 * scale
        guard spacing > 12 else { return }
        let dotR: CGFloat = 0.8
        let color = Color.landitTextTertiary.opacity(0.06)

        let startX = tx.truncatingRemainder(dividingBy: spacing) - spacing
        let startY = ty.truncatingRemainder(dividingBy: spacing) - spacing

        var gx = startX
        while gx < size.width + spacing {
            var gy = startY
            while gy < size.height + spacing {
                let rect = CGRect(x: gx - dotR, y: gy - dotR, width: dotR * 2, height: dotR * 2)
                context.fill(Ellipse().path(in: rect), with: .color(color))
                gy += spacing
            }
            gx += spacing
        }
    }

    private func drawArrowhead(context: GraphicsContext, from start: CGPoint, to end: CGPoint,
                                nodeRadius: CGFloat, color: Color, lineWidth: CGFloat) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let dist = sqrt(dx * dx + dy * dy)
        guard dist > 0 else { return }

        let nx = dx / dist
        let ny = dy / dist
        let tipX = end.x - nx * nodeRadius
        let tipY = end.y - ny * nodeRadius

        let arrowSize: CGFloat = max(6, 10 * scale)
        let angle: CGFloat = 0.4

        let leftX = tipX - arrowSize * (nx * cos(angle) - ny * sin(angle))
        let leftY = tipY - arrowSize * (ny * cos(angle) + nx * sin(angle))
        let rightX = tipX - arrowSize * (nx * cos(angle) + ny * sin(angle))
        let rightY = tipY - arrowSize * (ny * cos(angle) - nx * sin(angle))

        var arrow = Path()
        arrow.move(to: CGPoint(x: tipX, y: tipY))
        arrow.addLine(to: CGPoint(x: leftX, y: leftY))
        arrow.addLine(to: CGPoint(x: rightX, y: rightY))
        arrow.closeSubpath()

        context.fill(arrow, with: .color(color))
    }

    // MARK: - Gestures

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if zoomStart == nil { zoomStart = scale }
                let newScale = max(0.05, min(5.0, (zoomStart ?? scale) * value))
                let ratio = newScale / scale
                offset = CGPoint(x: offset.x * ratio, y: offset.y * ratio)
                scale = newScale
            }
            .onEnded { _ in zoomStart = nil }
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                if dragStart == nil { dragStart = offset }
                offset = CGPoint(x: (dragStart?.x ?? 0) + value.translation.width,
                                 y: (dragStart?.y ?? 0) + value.translation.height)
            }
            .onEnded { _ in dragStart = nil }
    }

    private func tapGesture(center: CGPoint) -> some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                let tapped = hitTest(point: value.location, center: center)
                selectedNodeId = (tapped == selectedNodeId) ? nil : tapped
            }
    }

    private func hitTest(point: CGPoint, center: CGPoint) -> String? {
        let tx = center.x + offset.x
        let ty = center.y + offset.y

        for node in arranged.reversed() {
            guard visibleTypes.contains(node.type) else { continue }
            let nx = node.position.x * scale + tx
            let ny = node.position.y * scale + ty
            let r = nodeVisualRadius(node.type) * scale + 8
            let dx = point.x - nx
            let dy = point.y - ny
            if dx * dx + dy * dy <= r * r {
                return node.id
            }
        }
        return nil
    }

    // MARK: - Detail Popover

    private func detailPopover(_ node: GraphNode) -> some View {
        VStack(alignment: .leading, spacing: LanditSpacing.xs) {
            HStack(spacing: LanditSpacing.sm) {
                ZStack {
                    Circle()
                        .fill(node.type.color.opacity(0.2))
                        .frame(width: 32, height: 32)
                    Image(systemName: node.type.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(node.type.color)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(node.label)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.landitTextPrimary)
                    Text(node.type.label)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.landitTextTertiary)
                }
                Spacer()
                Button { selectedNodeId = nil } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.landitTextTertiary.opacity(0.5))
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
            }

            Divider().background(Color.landitBorder)

            ForEach(node.metadata.sorted(by: { $0.key < $1.key }), id: \.key) { key, value in
                if !value.isEmpty {
                    HStack {
                        Text(key.capitalized)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.landitTextTertiary)
                        Spacer()
                        Text(value)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.landitTextPrimary)
                            .lineLimit(1)
                    }
                }
            }

            let connectedEdges = graph?.edges(for: node.id) ?? []
            if !connectedEdges.isEmpty {
                Divider().background(Color.landitBorder)
                Text("Connections")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.landitTextTertiary)

                ForEach(connectedEdges.prefix(8)) { edge in
                    let isSource = edge.sourceId == node.id
                    let neighborId = isSource ? edge.targetId : edge.sourceId
                    let neighbor = graph?.node(id: neighborId)
                    if let neighbor {
                        HStack(spacing: 4) {
                            Circle().fill(neighbor.type.color).frame(width: 6, height: 6)
                            Text(edge.relationship.label)
                                .font(.system(size: 10))
                                .foregroundStyle(Color.landitTextTertiary)
                            Image(systemName: isSource ? "arrow.right" : "arrow.left")
                                .font(.system(size: 8))
                                .foregroundStyle(Color.landitTextTertiary.opacity(0.5))
                            Text(neighbor.label)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(neighbor.type.color)
                                .lineLimit(1)
                        }
                    }
                }
                if connectedEdges.count > 8 {
                    Text("+\(connectedEdges.count - 8) more")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.landitTextTertiary)
                }
            }
        }
        .padding(LanditSpacing.md)
        .frame(width: 300)
        .background(Color.landitCard)
        .cornerRadius(LanditRadius.lg)
        .overlay(
            RoundedRectangle(cornerRadius: LanditRadius.lg)
                .stroke(Color.landitBorder.opacity(0.4), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.4), radius: 20, y: 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(LanditSpacing.lg)
    }

    // MARK: - Legend

    private var legend: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: LanditSpacing.sm) {
                ForEach(GraphNodeType.allCases, id: \.self) { type in
                    filterPill(type)
                }
                Text("Pinch to zoom  ·  Drag to pan  ·  Click for details")
                    .font(.landitCaption)
                    .foregroundStyle(Color.landitTextSecondary)
            }
            .padding(.horizontal, LanditSpacing.lg)
            .padding(.vertical, 10)
        }
        .background(Color.landitCard.opacity(0.6))
    }

    // MARK: - Data Loading

    private func loadGraph() async {
        isLoading = true
        error = nil
        do {
            let builder = ContextGraphBuilder()
            let built = try await builder.build()
            graph = built
            isLoading = false

            fitToView()
        } catch {
            self.error = "Failed to build graph: \(error.localizedDescription)"
            isLoading = false
        }
    }

    private func fitToView() {
        let nodes = graph?.nodes.filter { visibleTypes.contains($0.type) } ?? []
        let layout = GraphLayout(nodes: nodes, size: viewport)
        arranged = layout.nodes
        scale = layout.scale
        offset = .zero
        hoveredNodeId = nil
        selectedNodeId = nil
    }

    // MARK: - Export

    // Exports rebuild the graph without sample rows (KIN-18) rather than
    // reusing the rendered graph, which may include them.
    private func exportNaturalLanguage() {
        guard graph != nil else { return }
        Task {
            guard let text = await exportText(.naturalLanguage) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copiedFeedback = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedFeedback = false }
        }
    }

    private func exportJSON() {
        guard graph != nil else { return }
        Task {
            guard let json = await exportText(.json) else { return }
            presentJSONSavePanel(json)
        }
    }

    private func exportText(_ format: ContextGraphExportFormat) async -> String? {
        do {
            return try await ContextGraphViewModel().exportGraph(format: format)
        } catch {
            ToastManager.shared.show("Export failed: \(error.localizedDescription)", style: .error)
            return nil
        }
    }

    private func presentJSONSavePanel(_ json: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "landit_context.json"
        panel.begin { response in
            if response == .OK, let url = panel.url {
                try? json.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    // MARK: - Helpers

    private func edgeRenderColor(_ relationship: RelationshipType, highlighted: Bool) -> Color {
        let base: Color
        switch relationship {
        case .appliedTo: base = .landitBlue
        case .hasSkill: base = .landitGreen
        case .targetRole: base = .landitOrange
        case .knowsContact: base = .landitPurple
        case .worksAt: base = .landitPurple
        case .interviewedAt: base = .landitRed
        case .receivedOffer: base = .landitGreen
        case .contactFor: base = .landitPurple
        case .referredBy: base = .landitPurple
        case .requiresSkill: base = .landitGreen
        case .discovered: base = .landitYellow
        }
        return base.opacity(highlighted ? 0.7 : 0.3)
    }
}
