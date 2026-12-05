//
//  SpektraCamUI.swift
//  SpektraCam
//
//  Native Darkroom UI & ProMotion MetalKit Viewfinder for iPhone 13 Pro Max (6.7" 428x926 pt)
//  - Responsive Portrait & Landscape Cinema Layout (`GeometryReader` adaptive `VStack` vs side-by-side `HStack`)
//  - High-Resolution Video Controls: Resolution (720p / 1080p / 4K), Frame Rate (24 / 30 / 60 fps), Codec (HEVC / H.264 / ProRes 422)
//  - Interactive Tap-to-Focus & Exposure Reticle + Hardware Voice-Coil Manual Focus (0.00 Macro to 1.00 Infinity)
//  - Hong Kong Cinema Master Darkroom Recipes (Wong Kar-wai & Johnnie To)
//

import SwiftUI
import MetalKit
import CoreVideo
import CoreMedia
import AVFoundation
import UIKit

public struct MetalFilmViewfinder: UIViewRepresentable {
    public let cameraService: CameraCaptureService

    public init(cameraService: CameraCaptureService) {
        self.cameraService = cameraService
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(cameraService: cameraService)
    }

    public func makeUIView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.device = cameraService.metalRenderer?.device
        mtkView.framebufferOnly = false
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.preferredFramesPerSecond = 120
        mtkView.contentScaleFactor = UIScreen.main.scale
        mtkView.presentsWithTransaction = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
        mtkView.autoResizeDrawable = true
        mtkView.clearColor = MTLClearColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1.0)
        mtkView.delegate = context.coordinator
        return mtkView
    }

    public func updateUIView(_ uiView: MTKView, context: Context) {}

    public final class Coordinator: NSObject, MTKViewDelegate {
        let cameraService: CameraCaptureService
        private var lastRenderedRevision: UInt64 = 0

        init(cameraService: CameraCaptureService) {
            self.cameraService = cameraService
            super.init()
        }

        public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            lastRenderedRevision = 0
        }

        public func draw(in view: MTKView) {
            let snapshot = cameraService.latestFrameSnapshot()
            guard let pb = snapshot.pixelBuffer,
                  snapshot.combinedRevision != lastRenderedRevision,
                  let renderer = cameraService.metalRenderer else {
                return
            }

            guard renderer.tryAcquireViewfinderSlot() else {
                return
            }

            guard let drawable = view.currentDrawable else {
                renderer.releaseViewfinderSlot()
                return
            }

            let liveParams = cameraService.activeParameters
            let liveLogCurve = cameraService.logTransferCurve
            let recTarget = cameraService.isRecordingVideo
                ? cameraService.dequeueVideoRecordingBufferIfNeeded(cameraFrameID: snapshot.frameID)
                : nil
            let workEdge = cameraService.isCaptureModeVideo ? cameraService.videoResolution.metalWorkLongEdge : 1280

            let framePTS = snapshot.pts
            let serviceRef = self.cameraService

            let assistMask: Int32 = (cameraService.focusPeakingEnabled ? 1 : 0) | (cameraService.zebraAssistEnabled ? 2 : 0)
            let didRender = renderer.renderViewfinderDrawable(
                pixelBuffer: pb,
                params: liveParams,
                logCurve: liveLogCurve,
                drawable: drawable,
                recordingPixelBuffer: recTarget?.pixelBuffer,
                recordBakedFilm: recTarget?.bakeFilm ?? true,
                maxWorkLongEdge: workEdge,
                viewfinderAssistMask: assistMask,
                onRecordingFrameCompleted: recTarget.map { validRec in
                    return {
                        serviceRef.appendRecordedVideoFrame(validRec.pixelBuffer, pts: framePTS)
                    }
                }
            )

            if didRender {
                lastRenderedRevision = snapshot.combinedRevision
            }
        }
    }
}

private struct FilmStockCarouselStrip: View {
    @Binding var selectedNegID: String
    @Binding var selectedPrintID: String
    @Binding var activeRecipeID: String
    let onSelectRecipe: (HKCinemaRecipe) -> Void

    var body: some View {
        VStack(spacing: 4) {
            hkCinemaStrip
            cameraStocksStrip
            printStocksStrip
        }
    }

    private var hkCinemaStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(HKCinemaRecipeDatabase.recipes) { recipe in
                    let isSelected = (activeRecipeID == recipe.id)
                    Button {
                        onSelectRecipe(recipe)
                    } label: {
                        HStack(spacing: 4) {
                            Text(recipe.title)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(isSelected ? .black : .yellow)
                                .lineLimit(1)
                            Text("· \(recipe.stockSummary)")
                                .font(.system(size: 9, weight: .regular, design: .monospaced))
                                .foregroundColor(isSelected ? .black.opacity(0.85) : .gray)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(isSelected ? Color.yellow : Color(white: 0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(isSelected ? Color.yellow : Color.yellow.opacity(0.35), lineWidth: 1)
                        )
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var cameraStocksStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FilmStockDatabase.cameraStocks) { stock in
                        let isSelected = (selectedNegID == stock.id)
                        Button {
                            activeRecipeID = "standard_lab_neutral"
                            selectedNegID = stock.id
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(stock.name)
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundColor(isSelected ? .black : .white)
                                    .lineLimit(1)
                                Text("\(Int(stock.isoSpeed)) ISO · \(Int(stock.referenceKelvin))K")
                                    .font(.system(size: 9, weight: .regular, design: .monospaced))
                                    .foregroundColor(isSelected ? .black.opacity(0.8) : .gray)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(isSelected ? Color.orange : Color(white: 0.14))
                            .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                        .id(stock.id)
                    }
                }
            }
            .onChange(of: selectedNegID) { newID in
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var printStocksStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FilmStockDatabase.printStocks) { paper in
                        let isSelected = (selectedPrintID == paper.id)
                        Button {
                            selectedPrintID = paper.id
                        } label: {
                            Text("Print: \(paper.name)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundColor(isSelected ? .orange : .gray)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(white: 0.1))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(isSelected ? Color.orange : Color.clear, lineWidth: 1)
                                )
                                .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                        .id(paper.id)
                    }
                }
            }
            .onChange(of: selectedPrintID) { newID in
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

public enum DarkroomInspectorTab: String, CaseIterable, Identifiable {
    case cinemaFX = "★ Cinema Master"
    case exposure = "① Exposure & Focus"
    case optics   = "② Bloom"
    case couplers = "③ DIR & Push"
    case halation = "④ Halation"
    case grain    = "⑤ Grain"
    case enlarger = "⑥ Enlarger CMY"
    case scanner  = "⑦ Scanner"

    public var id: String { rawValue }
}

public struct SpektraCamMainView: View {
    @StateObject private var cameraService = CameraCaptureService()
    @State private var params = FilmSimulationParameters()
    @State private var activeRecipeID: String = "standard_lab_neutral"
    @State private var isApplyingRecipe: Bool = false
    @State private var selectedTab: DarkroomInspectorTab = .exposure
    @State private var showDarkroomDrawer: Bool = true

    // Tap-to-Focus & Split AE Metering Reticle State
    @State private var focusReticlePoint: CGPoint? = nil
    @State private var showFocusReticle: Bool = false
    @State private var aeReticlePoint: CGPoint? = nil
    @State private var showAEReticle: Bool = false
    @State private var dragStartEV: Float? = nil

    public init() {}

    public var body: some View {
        GeometryReader { rootGeo in
            let isLandscape = rootGeo.size.width > rootGeo.size.height

            ZStack {
                Color.black.ignoresSafeArea()

                if isLandscape {
                    landscapeBody(totalSize: rootGeo.size)
                } else {
                    portraitBody
                }
            }
            .onChange(of: isLandscape) { _ in
                syncInterfaceOrientation()
            }
        }
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.medium)
        .onAppear {
            cameraService.activeParameters = params
            cameraService.requestPermissionsAndSetup()
            syncInterfaceOrientation()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            syncInterfaceOrientation()
        }
        .onChange(of: params.negativeStockID) { newNegID in
            guard !isApplyingRecipe else { return }
            if activeRecipeID == "standard_lab_neutral" {
                // Reset any leftover HK Cinema artistic CC/split-tone/bleach overrides when choosing a standalone film stock
                params.pushPullStops = 0.0
                params.dirCouplerAmount = 1.0
                params.dichroicYellowCC = 0.0
                params.dichroicMagentaCC = 0.0
                params.dichroicCyanCC = 0.0
                params.shadowSplitGreenMagenta = 0.0
                params.shadowSplitTealRed = 0.0
                params.highlightWarmthGold = 0.0
                params.crossProcessAmount = 0.0
                params.chiaroscuroContrast = 0.0
                params.bleachBypassAmount = 0.0
                params.wideAngleDistortion = 0.0
                params.stepPrintTrail = 0.0
                params.opticalVignettingStrength = 0.25
            }
            let neg = FilmStockDatabase.cameraStock(withID: newNegID)
            if neg.isMonochrome {
                if params.printStockID != "ilford_multigrade_fb" {
                    params.printStockID = "ilford_multigrade_fb"
                }
            } else if neg.processType == "ECN-2" {
                if params.printStockID == "ilford_multigrade_fb" || params.printStockID == "kodak_endura_premier" {
                    params.printStockID = "kodak_vision_2383"
                }
            } else if !neg.isReversal {
                if params.printStockID == "ilford_multigrade_fb" || params.printStockID == "kodak_premier_2393" {
                    params.printStockID = "kodak_endura_premier"
                }
            }
        }
        .onChange(of: params) { newValue in
            cameraService.activeParameters = newValue
        }
    }

    private func syncInterfaceOrientation() {
        let scenes = UIApplication.shared.connectedScenes
        if let windowScene = scenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene
            ?? (scenes.first as? UIWindowScene) {
            cameraService.updateInterfaceOrientation(windowScene.interfaceOrientation)
        }
    }

    // MARK: - Portrait Layout (Classic Vertical Darkroom)
    private var portraitBody: some View {
        VStack(spacing: 5) {
            topTelemetryHeader

            GeometryReader { geo in
                let vfWidth = geo.size.width
                let vfHeight = max(min(geo.size.height, vfWidth * (4.0 / 3.0)), 120.0)
                viewfinderContainer(vfWidth: vfWidth, vfHeight: vfHeight, isLandscape: false)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)

            stockCarouselView

            if showDarkroomDrawer {
                darkroomParameterDrawer(height: 136)
            }

            bottomShutterDeck(compact: false)
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    // MARK: - Landscape Cinema Layout (Side-by-Side 4:3 Viewfinder + Right Control Deck)
    private func landscapeBody(totalSize: CGSize) -> some View {
        let rightPanelWidth = min(max(totalSize.width * 0.40, 270), 340)

        return HStack(spacing: 8) {
            GeometryReader { geo in
                let vfHeight = geo.size.height
                let vfWidth = max(min(geo.size.width, vfHeight * (4.0 / 3.0)), 160.0)
                viewfinderContainer(vfWidth: vfWidth, vfHeight: vfHeight, isLandscape: true)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)

            VStack(spacing: 5) {
                topTelemetryHeader
                stockCarouselView

                if showDarkroomDrawer {
                    darkroomParameterDrawer(height: max(84, totalSize.height - 235))
                } else {
                    Spacer(minLength: 0)
                }

                bottomShutterDeck(compact: true)
            }
            .frame(width: rightPanelWidth)
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private var stockCarouselView: some View {
        FilmStockCarouselStrip(
            selectedNegID: $params.negativeStockID,
            selectedPrintID: $params.printStockID,
            activeRecipeID: $activeRecipeID,
            onSelectRecipe: { recipe in
                isApplyingRecipe = true
                activeRecipeID = recipe.id
                var updated = params
                updated.applyHKCinemaRecipe(recipe)
                updated.lensFocalLengthMM = cameraService.activeLens.nominalFocalMM
                params = updated
                cameraService.activeParameters = updated
                cameraService.statusBannerText = "HK Cinema: \(recipe.title) (\(recipe.stockSummary))"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    isApplyingRecipe = false
                }
            }
        )
    }

    private func viewfinderContainer(vfWidth: CGFloat, vfHeight: CGFloat, isLandscape: Bool) -> some View {
        ZStack(alignment: .bottom) {
            ZStack(alignment: .topLeading) {
                MetalFilmViewfinder(cameraService: cameraService)
                    .frame(width: vfWidth, height: vfHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(cameraService.isRecordingVideo ? Color.red : Color.orange.opacity(0.45), lineWidth: cameraService.isRecordingVideo ? 2 : 1)
                    )
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let dy = value.translation.height
                                if abs(dy) > 12 {
                                    if dragStartEV == nil {
                                        dragStartEV = cameraService.exposureBiasEV
                                    }
                                    if let baseEV = dragStartEV {
                                        let deltaEV = Float(-dy / 90.0)
                                        cameraService.setExposureBiasEV(baseEV + deltaEV)
                                    }
                                }
                            }
                            .onEnded { value in
                                if dragStartEV != nil {
                                    dragStartEV = nil
                                    return
                                }
                                let loc = value.location
                                let clampedX = max(24.0, min(vfWidth - 24.0, loc.x))
                                let clampedY = max(24.0, min(vfHeight - 24.0, loc.y))
                                let nx = clampedX / max(vfWidth, 1.0)
                                let ny = clampedY / max(vfHeight, 1.0)
                                let devicePt: CGPoint
                                switch cameraService.currentVideoOrientation {
                                case .landscapeRight:
                                    devicePt = CGPoint(x: 1.0 - nx, y: 1.0 - ny)
                                case .landscapeLeft:
                                    devicePt = CGPoint(x: nx, y: ny)
                                default:
                                    devicePt = CGPoint(x: ny, y: 1.0 - nx)
                                }

                                if cameraService.splitAEAFEnabled {
                                    // Alternate tap or explicit split: tap sets AF Box, long/second tap sets AE Circle
                                    if !showFocusReticle || showAEReticle {
                                        focusReticlePoint = CGPoint(x: clampedX, y: clampedY)
                                        withAnimation(.spring(response: 0.22, dampingFraction: 0.68)) {
                                            showFocusReticle = true
                                        }
                                        cameraService.setFocusOnly(at: devicePt)
                                    } else {
                                        aeReticlePoint = CGPoint(x: clampedX, y: clampedY)
                                        withAnimation(.spring(response: 0.22, dampingFraction: 0.68)) {
                                            showAEReticle = true
                                        }
                                        cameraService.setExposeOnly(at: devicePt)
                                    }
                                } else {
                                    focusReticlePoint = CGPoint(x: clampedX, y: clampedY)
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.68)) {
                                        showFocusReticle = true
                                        showAEReticle = false
                                    }
                                    cameraService.focusAndExpose(at: devicePt)
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                        if !cameraService.splitAEAFEnabled {
                                            withAnimation(.easeOut(duration: 0.25)) {
                                                showFocusReticle = false
                                            }
                                        }
                                    }
                                }
                            }
                    )

                // Top Live Cinema Telemetry Bar (ISO · Shutter · EV · Focus)
                HStack(spacing: 8) {
                    Text(String(format: "ISO %.0f", cameraService.liveISO))
                    Text("·")
                    Text("1/\(cameraService.liveShutterDenominator)s")
                    Text("·")
                    Text(String(format: "%.0fK", cameraService.liveWBKelvin))
                    Text("·")
                    Text(String(format: "EV %+.1f", cameraService.exposureBiasEV))
                    Text("·")
                    Text(cameraService.isManualFocusMode
                         ? String(format: "MF %.2f", cameraService.manualFocusLensPosition)
                         : String(format: "AF %.2f", cameraService.liveLensPosition))
                    if cameraService.exposureMode != .auto {
                        Text(cameraService.exposureMode.rawValue)
                            .foregroundColor(.black)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.cyan)
                            .cornerRadius(3)
                    }
                    Spacer()
                    if cameraService.isCaptureModeVideo {
                        Text(cameraService.recordAudioEnabled ? "MIC ON" : "MUTE")
                            .foregroundColor(cameraService.recordAudioEnabled ? .green : .red)
                    }
                }
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundColor(.white.opacity(0.92))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.55))
                .cornerRadius(6)
                .padding(8)

                if showFocusReticle, let pt = focusReticlePoint {
                    ZStack {
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.yellow, lineWidth: 1.8)
                            .frame(width: 58, height: 58)
                        Text("AF")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundColor(.yellow)
                            .offset(y: -36)
                        Circle()
                            .fill(Color.yellow)
                            .frame(width: 5, height: 5)
                    }
                    .position(x: pt.x, y: pt.y)
                }

                if showAEReticle, let aePt = aeReticlePoint {
                    ZStack {
                        Circle()
                            .stroke(Color.cyan, lineWidth: 1.8)
                            .frame(width: 52, height: 52)
                        Text("AE")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundColor(.cyan)
                            .offset(y: -33)
                    }
                    .position(x: aePt.x, y: aePt.y)
                }
            }

            VStack(spacing: 5) {
                if cameraService.isManualFocusMode {
                    HStack(spacing: 6) {
                        Text("MF")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(.yellow)
                        Text("Macro")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.gray)
                        Slider(
                            value: Binding(
                                get: { cameraService.manualFocusLensPosition },
                                set: { newVal in cameraService.setManualFocusLensPosition(newVal) }
                            ),
                            in: 0.0...1.0
                        )
                        .tint(.yellow)
                        Text("∞")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(.gray)
                        Text(String(format: "%.2f", cameraService.manualFocusLensPosition))
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(.yellow)
                            .frame(width: 32, alignment: .trailing)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.75))
                    .cornerRadius(10)
                    .padding(.horizontal, 8)
                }

                HStack(spacing: 4) {
                    lensSelectorPill
                    Spacer(minLength: 2)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            Button {
                                cameraService.focusPeakingEnabled.toggle()
                            } label: {
                                Text("PEAK")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(cameraService.focusPeakingEnabled ? .black : .green)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .background(cameraService.focusPeakingEnabled ? Color.green : Color.black.opacity(0.68))
                                    .cornerRadius(10)
                            }
                            .buttonStyle(.plain)

                            Button {
                                cameraService.zebraAssistEnabled.toggle()
                            } label: {
                                Text("ZEBRA")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(cameraService.zebraAssistEnabled ? .black : .red)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .background(cameraService.zebraAssistEnabled ? Color.red : Color.black.opacity(0.68))
                                    .cornerRadius(10)
                            }
                            .buttonStyle(.plain)

                            Button {
                                cameraService.toggleExposureLock()
                            } label: {
                                Text(cameraService.exposureMode == .locked ? "AE-L" : "AE")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(cameraService.exposureMode != .auto ? .black : .cyan)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .background(cameraService.exposureMode != .auto ? Color.cyan : Color.black.opacity(0.68))
                                    .cornerRadius(10)
                            }
                            .buttonStyle(.plain)

                            Button {
                                cameraService.toggleWhiteBalanceLock()
                            } label: {
                                Text(cameraService.wbMode == .auto ? "AWB" : (cameraService.wbMode == .locked ? "WB-L" : "\(Int(cameraService.manualWBKelvin))K"))
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(cameraService.wbMode != .auto ? .black : .mint)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .background(cameraService.wbMode != .auto ? Color.mint : Color.black.opacity(0.68))
                                    .cornerRadius(10)
                            }
                            .buttonStyle(.plain)

                            Button {
                                cameraService.splitAEAFEnabled.toggle()
                                if !cameraService.splitAEAFEnabled {
                                    showAEReticle = false
                                    showFocusReticle = false
                                }
                            } label: {
                                Text("SPLIT")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(cameraService.splitAEAFEnabled ? .black : .white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .background(cameraService.splitAEAFEnabled ? Color.cyan : Color.black.opacity(0.68))
                                    .cornerRadius(10)
                            }
                            .buttonStyle(.plain)

                            Button {
                                if cameraService.isManualFocusMode {
                                    cameraService.resetToContinuousAutoFocus()
                                } else {
                                    cameraService.setManualFocusLensPosition(cameraService.manualFocusLensPosition)
                                }
                            } label: {
                                Text(cameraService.isManualFocusMode ? String(format: "MF %.2f", cameraService.manualFocusLensPosition) : "AF-C")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(cameraService.isManualFocusMode ? .black : .yellow)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .background(cameraService.isManualFocusMode ? Color.yellow : Color.black.opacity(0.68))
                                    .cornerRadius(10)
                            }
                            .buttonStyle(.plain)

                            Button {
                                let currentNeg = params.negativeStockID
                                let currentPrt = params.printStockID
                                var fresh = FilmSimulationParameters()
                                fresh.negativeStockID = currentNeg
                                fresh.printStockID = currentPrt
                                fresh.lensFocalLengthMM = cameraService.activeLens.nominalFocalMM
                                activeRecipeID = "standard_lab_neutral"
                                params = fresh
                                cameraService.activeParameters = fresh
                                cameraService.resetToContinuousAutoFocus()
                                cameraService.resetToAutoExposure()
                                cameraService.resetToAutoWhiteBalance()
                            } label: {
                                Text("RST")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.68))
                                    .cornerRadius(10)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        .frame(width: vfWidth, height: vfHeight)
    }

    private var topTelemetryHeader: some View {
        let neg = FilmStockDatabase.cameraStock(withID: params.negativeStockID)
        let prt = FilmStockDatabase.printStock(withID: params.printStockID)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(neg.name) → \(prt.name)")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(.orange)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(cameraService.statusBannerText)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(cameraService.isProcessing12MPPhoto ? .yellow : (cameraService.isRecordingVideo ? .red : .gray))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer()
            Text(params.filmFormatGate.shortBadge)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.12))
                .cornerRadius(6)
        }
    }

    private var lensSelectorPill: some View {
        HStack(spacing: 4) {
            ForEach(iPhone13ProMaxLens.allCases) { lens in
                Button {
                    cameraService.switchLens(to: lens)
                } label: {
                    Text(lens.focalLengthLabel)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(cameraService.activeLens == lens ? .black : .white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .background(cameraService.activeLens == lens ? Color.orange : Color.black.opacity(0.68))
                        .cornerRadius(12)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func darkroomParameterDrawer(height: CGFloat) -> some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(DarkroomInspectorTab.allCases) { tab in
                        Button {
                            selectedTab = tab
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(selectedTab == tab ? .black : .white)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(selectedTab == tab ? Color.yellow : Color(white: 0.16))
                                .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 7) {
                    switch selectedTab {
                    case .cinemaFX:
                        paramSlider(title: "Shadow Mercury Green / Magenta", value: $params.shadowSplitGreenMagenta, range: -1.0...1.0, unit: "")
                        paramSlider(title: "Shadow Electric Blue / Crimson", value: $params.shadowSplitTealRed, range: -1.0...1.0, unit: "")
                        paramSlider(title: "Highlight Tungsten Amber Gold", value: $params.highlightWarmthGold, range: -1.0...1.0, unit: "")
                        paramSlider(title: "Milkyway Chiaroscuro Noir Toe", value: $params.chiaroscuroContrast, range: 0.0...1.0, unit: "")
                        paramSlider(title: "E-6/ECN-2 Cross-Process Warp", value: $params.crossProcessAmount, range: 0.0...1.0, unit: "")
                        paramSlider(title: "Kinoptik 9.8mm Barrel Distortion", value: $params.wideAngleDistortion, range: 0.0...1.0, unit: "")
                        paramSlider(title: "Doyle Step-Printing Trail (8fps)", value: $params.stepPrintTrail, range: 0.0...1.0, unit: "")

                    case .exposure:
                        HStack(spacing: 8) {
                            Text("Focus Mode")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundColor(.white)
                            Spacer()
                            Button {
                                cameraService.resetToContinuousAutoFocus()
                            } label: {
                                Text("AF-C (Tap VF)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(!cameraService.isManualFocusMode ? .black : .white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(!cameraService.isManualFocusMode ? Color.yellow : Color(white: 0.22))
                                    .cornerRadius(6)
                            }
                            .buttonStyle(.plain)

                            Button {
                                cameraService.setManualFocusLensPosition(cameraService.manualFocusLensPosition)
                            } label: {
                                Text("Manual (MF)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(cameraService.isManualFocusMode ? .black : .white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(cameraService.isManualFocusMode ? Color.yellow : Color(white: 0.22))
                                    .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                        }

                        if cameraService.isManualFocusMode {
                            paramSlider(
                                title: "Manual Focus Position (Macro ↔ ∞)",
                                value: Binding(
                                    get: { cameraService.manualFocusLensPosition },
                                    set: { newVal in cameraService.setManualFocusLensPosition(newVal) }
                                ),
                                range: 0.0...1.0,
                                unit: ""
                            )
                        }

                        // Industrial Hardware Exposure Mode (AE / AE-L / Manual ISO + Shutter)
                        HStack(spacing: 6) {
                            Text("Exposure")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundColor(.white)
                            Spacer()
                            ForEach(ExposureControlMode.allCases) { mode in
                                Button {
                                    switch mode {
                                    case .auto:
                                        cameraService.resetToAutoExposure()
                                    case .locked:
                                        if cameraService.exposureMode != .locked {
                                            cameraService.toggleExposureLock()
                                        }
                                    case .manual:
                                        cameraService.setManualExposure(
                                            iso: cameraService.liveISO,
                                            shutterDenominator: cameraService.liveShutterDenominator
                                        )
                                    }
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundColor(cameraService.exposureMode == mode ? .black : .cyan)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(cameraService.exposureMode == mode ? Color.cyan : Color(white: 0.22))
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if cameraService.exposureMode == .manual {
                            paramSlider(
                                title: "Hardware ISO",
                                value: Binding(
                                    get: { cameraService.manualISO },
                                    set: { newISO in
                                        cameraService.setManualExposure(iso: newISO, shutterDenominator: cameraService.manualShutterDenominator)
                                    }
                                ),
                                range: cameraService.minSupportedISO...max(cameraService.minSupportedISO + 10, cameraService.maxSupportedISO),
                                unit: "ISO"
                            )
                            HStack(spacing: 6) {
                                Text("Shutter")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundColor(.white)
                                Spacer()
                                Picker("Shutter", selection: Binding(
                                    get: { cameraService.manualShutterDenominator },
                                    set: { newDenom in
                                        cameraService.setManualExposure(iso: cameraService.manualISO, shutterDenominator: newDenom)
                                    }
                                )) {
                                    ForEach([24, 30, 48, 50, 60, 100, 120, 250, 500, 1000, 2000], id: \.self) { d in
                                        Text("1/\(d)s").tag(d)
                                    }
                                }
                                .pickerStyle(.menu)

                                Button {
                                    let target180 = cameraService.videoFrameRate.rawValue * 2
                                    cameraService.setManualExposure(iso: cameraService.manualISO, shutterDenominator: target180)
                                } label: {
                                    Text("180°")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundColor(.black)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 4)
                                        .background(Color.cyan)
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                        } else {
                            paramSlider(
                                title: "Hardware EV Bias",
                                value: Binding(
                                    get: { cameraService.exposureBiasEV },
                                    set: { newEV in cameraService.setExposureBiasEV(newEV) }
                                ),
                                range: -3.0...3.0,
                                unit: "EV"
                            )
                        }

                        Toggle("12MP Apple ProRAW / DNG", isOn: $params.captureProRAW12MP)
                            .font(.system(size: 11, design: .monospaced))
                        Toggle("Auto WB & Exposure (RAW)", isOn: $params.autoWhiteBalanceAndExposure)
                            .font(.system(size: 11, design: .monospaced))
                        Toggle("Also Save Original DNG", isOn: $cameraService.alsoSaveRawDNG)
                            .font(.system(size: 11, design: .monospaced))
                        paramSlider(title: "Negative Exposure EV", value: $params.exposureCompensationEV, range: -4.0...4.0, unit: "EV")
                        Toggle("Auto Print EV Compensation", isOn: $params.autoPrintExposureComp)
                            .font(.system(size: 11, design: .monospaced))
                        paramSlider(title: "Optical Vignetting (cos⁴θ)", value: $params.opticalVignettingStrength, range: 0.0...1.0, unit: "")
                        // Industrial Hardware White Balance (AWB / WB-L / Custom Kelvin + Tint + Cinema Presets)
                        HStack(spacing: 6) {
                            Text("Hardware WB")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundColor(.white)
                            Spacer()
                            ForEach(WhiteBalanceControlMode.allCases) { mode in
                                Button {
                                    switch mode {
                                    case .auto:
                                        cameraService.resetToAutoWhiteBalance()
                                    case .locked:
                                        if cameraService.wbMode != .locked {
                                            cameraService.toggleWhiteBalanceLock()
                                        }
                                    case .custom:
                                        cameraService.setManualWhiteBalance(
                                            kelvin: cameraService.liveWBKelvin,
                                            tint: cameraService.liveWBTint
                                        )
                                    }
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundColor(cameraService.wbMode == mode ? .black : .mint)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(cameraService.wbMode == mode ? Color.mint : Color(white: 0.22))
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if cameraService.wbMode == .custom {
                            paramSlider(
                                title: "WB Kelvin (Hardware)",
                                value: Binding(
                                    get: { cameraService.manualWBKelvin },
                                    set: { newK in
                                        cameraService.setManualWhiteBalance(kelvin: newK, tint: cameraService.manualWBTint)
                                    }
                                ),
                                range: 2500.0...9500.0,
                                unit: "K"
                            )
                            paramSlider(
                                title: "WB Tint (Green ↔ Magenta)",
                                value: Binding(
                                    get: { cameraService.manualWBTint },
                                    set: { newT in
                                        cameraService.setManualWhiteBalance(kelvin: cameraService.manualWBKelvin, tint: newT)
                                    }
                                ),
                                range: -100.0...100.0,
                                unit: ""
                            )
                            HStack(spacing: 6) {
                                ForEach([("3200K", Float(3200)), ("4300K", Float(4300)), ("5600K", Float(5600)), ("6500K", Float(6500))], id: \.0) { label, kVal in
                                    Button {
                                        cameraService.setManualWhiteBalance(kelvin: kVal, tint: 0.0)
                                    } label: {
                                        Text(label)
                                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                            .foregroundColor(abs(cameraService.manualWBKelvin - kVal) < 150 ? .black : .mint)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 4)
                                            .background(abs(cameraService.manualWBKelvin - kVal) < 150 ? Color.mint : Color(white: 0.18))
                                            .cornerRadius(5)
                                    }
                                    .buttonStyle(.plain)
                                }
                                Spacer()
                            }
                        }

                        paramSlider(title: "Film Emulsion Color Temp", value: $params.sceneIlluminantKelvin, range: 2800...9000, unit: "K")

                    case .optics:
                        Picker("Optical Diffusion Filter", selection: $params.diffusionModel) {
                            ForEach(OpticalDiffusionModel.allCases) { model in
                                Text(model.displayName).tag(model)
                            }
                        }
                        .pickerStyle(.menu)
                        .onChange(of: params.diffusionModel) { model in
                            switch model {
                            case .none:            params.bloomStrength = 0.00
                            case .blackProMist1_8: params.bloomStrength = 0.14
                            case .blackProMist1_4: params.bloomStrength = 0.28
                            case .blackProMist1_2: params.bloomStrength = 0.46
                            case .glimmerglass1_4: params.bloomStrength = 0.25
                            case .vintageSoftLens: params.bloomStrength = 0.36
                            }
                        }
                        paramSlider(title: "Bloom / Mist Strength", value: $params.bloomStrength, range: 0.0...1.0, unit: "")
                        paramSlider(title: "Bloom Highlight Cutoff", value: $params.bloomHighlightThreshold, range: 0.15...1.2, unit: "")
                        paramSlider(title: "Scatter Radius", value: $params.bloomRadiusMicrometers, range: 30.0...450.0, unit: "µm")

                    case .couplers:
                        paramSlider(title: "Push / Pull Process", value: $params.pushPullStops, range: -2.0...3.0, unit: "Stops")
                        paramSlider(title: "DIR Coupler Interlayer Inhibition", value: $params.dirCouplerAmount, range: 0.0...2.0, unit: "")
                        paramSlider(title: "DIR Eberhard Edge Radius", value: $params.dirDiffusionRadiusMicrometers, range: 2.0...60.0, unit: "µm")
                        paramSlider(title: "Developer Exhaustion", value: $params.developerExhaustion, range: 0.0...0.8, unit: "")
                        paramSlider(title: "Bleach Bypass (Silver Retention)", value: $params.bleachBypassAmount, range: 0.0...1.0, unit: "")

                    case .halation:
                        Toggle("Anti-Halation Base Scatter", isOn: $params.halationEnabled)
                            .font(.system(size: 11, design: .monospaced))
                        paramSlider(title: "Red Layer Halation Strength", value: $params.halationStrengthRGB.x, range: 0.0...0.25, unit: "")
                        paramSlider(title: "Green Layer Halation Strength", value: $params.halationStrengthRGB.y, range: 0.0...0.10, unit: "")
                        paramSlider(title: "Red Halation Scatter Sigma", value: $params.halationRadiusMicrometers.x, range: 40.0...500.0, unit: "µm")
                        paramSlider(title: "Frieser Emulsion Scatter", value: $params.inEmulsionScatterMicrometers, range: 0.0...25.0, unit: "µm")

                    case .grain:
                        Picker("Film Format Gate Size", selection: $params.filmFormatGate) {
                            ForEach(FilmFormatGate.allCases) { gate in
                                Text(gate.displayName).tag(gate)
                            }
                        }
                        .pickerStyle(.menu)
                        paramSlider(title: "Silver Halide Grain Density", value: $params.grainStrength, range: 0.0...2.5, unit: "×")
                        paramSlider(title: "High-Density Grain Uniformity", value: $params.grainUniformity, range: 0.5...1.5, unit: "")

                    case .enlarger:
                        Picker("Print Stage Mode", selection: $params.printPipelineMode) {
                            ForEach(DarkroomPrintPipelineMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        Picker("Enlarger Head", selection: $params.enlargerLightSource) {
                            ForEach(EnlargerLightSourceType.allCases) { src in
                                Text(src.displayName).tag(src)
                            }
                        }
                        .pickerStyle(.menu)
                        paramSlider(title: "Dichroic Yellow Filter (Warm/Cold)", value: $params.dichroicYellowCC, range: -60.0...60.0, unit: "CC")
                        paramSlider(title: "Dichroic Magenta Filter (Green/Mag)", value: $params.dichroicMagentaCC, range: -60.0...60.0, unit: "CC")
                        paramSlider(title: "Dichroic Cyan Filter", value: $params.dichroicCyanCC, range: -60.0...60.0, unit: "CC")
                        paramSlider(title: "Enlarger Print Exposure", value: $params.printExposureEV, range: -2.5...2.5, unit: "EV")
                        paramSlider(title: "Print Paper Contrast Gamma", value: $params.printGammaContrast, range: 0.65...1.45, unit: "×")
                        paramSlider(title: "Paper Pre-Flashing (Highlight Save)", value: $params.preflashExposureEV, range: -6.0...(-1.0), unit: "EV")
                        paramSlider(title: "Ilford Multigrade Contrast (00–5)", value: $params.bwMultigradeFilterGrade, range: 0.0...5.0, unit: "G")

                    case .scanner:
                        Picker("Target Display Space", selection: $params.outputColorSpace) {
                            ForEach(TargetDisplayColorSpace.allCases) { space in
                                Text(space.displayName).tag(space)
                            }
                        }
                        .pickerStyle(.segmented)
                        paramSlider(title: "Scanner Veiling Glare", value: $params.scannerVeilingGlare, range: 0.0...0.05, unit: "")
                        paramSlider(title: "Scanner Black Point Offset", value: $params.blackPointOffset, range: -0.08...0.08, unit: "")
                        paramSlider(title: "Scanner White Point Gain", value: $params.whitePointOffset, range: -0.15...0.15, unit: "")
                    }
                }
                .padding(8)
            }
            .frame(height: height)
            .background(Color(white: 0.09))
            .cornerRadius(10)
        }
    }

    private func paramSlider(title: String, value: Binding<Float>, range: ClosedRange<Float>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "%.2f %@", value.wrappedValue, unit))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.orange)
                    .lineLimit(1)
            }
            Slider(value: value, in: range)
                .tint(.orange)
        }
    }

    private func bottomShutterDeck(compact: Bool) -> some View {
        VStack(spacing: 5) {
            if cameraService.isCaptureModeVideo {
                VStack(spacing: 4) {
                    // Resolution (720p / 1080p / 4K), FPS (24 / 30 / 60), Codec (HEVC / H.264 / ProRes 422)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Picker("Resolution", selection: $cameraService.videoResolution) {
                                ForEach(VideoResolutionPreset.allCases) { res in
                                    Text(res.rawValue).tag(res)
                                }
                            }
                            .pickerStyle(.menu)
                            .disabled(cameraService.isRecordingVideo)

                            Picker("FPS", selection: $cameraService.videoFrameRate) {
                                ForEach(VideoFrameRateOption.allCases) { fps in
                                    Text(fps.label).tag(fps)
                                }
                            }
                            .pickerStyle(.menu)
                            .disabled(cameraService.isRecordingVideo)

                            Picker("Codec", selection: $cameraService.videoCodec) {
                                ForEach(VideoCodecSelection.allCases) { codec in
                                    Text(codec.rawValue).tag(codec)
                                }
                            }
                            .pickerStyle(.menu)
                            .disabled(cameraService.isRecordingVideo)

                            Button {
                                cameraService.recordAudioEnabled.toggle()
                            } label: {
                                Text(cameraService.recordAudioEnabled ? "MIC ON" : "MUTE")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(cameraService.recordAudioEnabled ? .black : .white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(cameraService.recordAudioEnabled ? Color.green : Color(white: 0.25))
                                    .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                            .disabled(cameraService.isRecordingVideo)
                        }
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Picker("Video Mode", selection: $cameraService.videoPipelineMode) {
                            ForEach(VideoRecordingPipelineMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        Picker("Log Curve", selection: $cameraService.logTransferCurve) {
                            ForEach(LogEncodingTransferFunction.allCases) { curve in
                                Text(curve.displayName).tag(curve)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
            }

            HStack(spacing: compact ? 12 : 24) {
                Button {
                    cameraService.isCaptureModeVideo.toggle()
                } label: {
                    Text(cameraService.isCaptureModeVideo ? "LOG VIDEO" : "12MP FILM")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.black)
                        .lineLimit(1)
                        .padding(.horizontal, compact ? 9 : 12)
                        .padding(.vertical, 8)
                        .background(cameraService.isCaptureModeVideo ? Color.red : Color.orange)
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)

                Button {
                    if cameraService.isCaptureModeVideo {
                        cameraService.toggleVideoRecording()
                    } else {
                        cameraService.captureRAWPhoto()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .stroke(Color.white, lineWidth: 3)
                            .frame(width: compact ? 50 : 60, height: compact ? 50 : 60)
                        Circle()
                            .fill(cameraService.isCaptureModeVideo ? Color.red : Color.orange)
                            .frame(width: cameraService.isRecordingVideo ? (compact ? 22 : 28) : (compact ? 38 : 48),
                                   height: cameraService.isRecordingVideo ? (compact ? 22 : 28) : (compact ? 38 : 48))
                            .opacity(cameraService.isProcessing12MPPhoto ? 0.65 : 1.0)
                            .animation(.easeInOut(duration: 0.15), value: cameraService.isRecordingVideo)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    showDarkroomDrawer.toggle()
                } label: {
                    Text(showDarkroomDrawer ? "HIDE LAB" : "DARKROOM")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, compact ? 9 : 12)
                        .padding(.vertical, 8)
                        .background(Color(white: 0.2))
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
            }
        }
    }
}