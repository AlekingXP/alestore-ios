//
//  OnboardingView.swift
//  SideStore
//
//  Created by SternXD on 9/13/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Minimuxer
import SwiftUI
import UniformTypeIdentifiers

struct OnboardingView: View {
    var onFinish: (() -> Void)? = nil
    @State private var currentStep = 0
    private let totalSteps = 5

    var body: some View {
        ZStack {
            #if !os(tvOS)
                Color(.systemBackground).ignoresSafeArea()
            #else
                Color.black.ignoresSafeArea()
            #endif

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                ZStack {
                    switch currentStep {
                    case 0: WelcomeStep(onNext: { go(to: 1) })
                    case 1: PairingFileStep(onNext: { go(to: 2) })
                    case 2: LocalDevVPNStep(onNext: { go(to: 3) })
                    case 3: AppleIDStep(onNext: { go(to: 4) })
                    default: CompleteStep(onFinish: complete)
                    }
                }
                #if !os(tvOS)
                // a la vez que el desplazamiento de cada paso: si tuviera prioridad, se quedaría con el toque. Y solo desde el borde, donde no hay botones: si
                // empezara sobre uno, también lo pulsaría
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24).onEnded { value in
                        if canGoBack, value.startLocation.x < 24, value.translation.width > 50, value.translation.width > 2 * abs(value.translation.height) {
                            go(to: currentStep - 1)
                        }
                    }
                )
                #endif
            }
        }
    }

    private var canGoBack: Bool { currentStep > 0 && currentStep < totalSteps - 1 }

    private func go(to step: Int) {
        withAnimation(.easeInOut(duration: 0.25)) { currentStep = step }
    }

    private var topBar: some View {
        ZStack {
            HStack(spacing: 6) {
                ForEach(0 ..< totalSteps, id: \.self) { index in
                    Circle()
                        .fill(index == currentStep ? Color.accentColor : Color.primary.opacity(0.18))
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: NSLocalizedString("Step %d of %d", comment: ""), currentStep + 1, totalSteps))

            if canGoBack {
                HStack {
                    SwiftUI.Button(action: { go(to: currentStep - 1) }) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.accentColor)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(NSLocalizedString("Back", comment: ""))
                    Spacer()
                }
            }
        }
        .frame(height: 44)
    }

    private func complete() {
        UserDefaults.standard.hasCompletedOnboarding = true
        UserDefaults.standard.synchronize()
        onFinish?()
    }
}

/// Lo de cada paso va en medio y se desplaza si con la letra grande no cabe. Sus botones se quedan siempre abajo.
private struct StepLayout<Content: View, Actions: View>: View {
    @ViewBuilder var content: () -> Content
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { page in
                ScrollView {
                    VStack(spacing: 24, content: content)
                        .padding(.vertical, 24)
                        .frame(maxWidth: .infinity, minHeight: page.size.height)
                }
            }

            VStack(spacing: 2, content: actions)
                .frame(maxWidth: 420)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 8)
        }
    }
}

private struct StepTitle: View {
    let title: String
    let explanation: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 8) {
            // con la letra máxima, «Emparejamiento» no cabe entero en un iPhone de 375 puntos y se partía
            Text(title)
                .font(.title.bold())
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityAddTraits(.isHeader)
            Text(explanation)
                .font(.subheadline)
                .foregroundColor(.explanation)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, typeSize.isAccessibilitySize ? 16 : 32)
    }
}

/// Dos enlaces cortos, uno al lado del otro. Con letra grande no caben, y van uno debajo del otro.
private struct LinkRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: () -> Content

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 4, content: content)
        } else {
            HStack(spacing: 24, content: content)
        }
    }
}

/// Por qué no salió algo. El color lo lleva el ícono: el rojo de iOS sobre blanco se queda en 3,5 a 1.
private struct StepError: View {
    let reason: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
                .accessibilityHidden(true)
            Text(reason)
                .foregroundColor(.explanation)
        }
        .font(.footnote)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 16)
    }
}

private struct StepButton: View {
    let title: String
    var isReady = true
    let action: () -> Void

    var body: some View {
        SwiftUI.Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundColor(isReady ? .onAccent : .explanation)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(isReady ? Color.accentColor : Color.primary.opacity(0.08))
                .cornerRadius(14)
        }
        .disabled(!isReady)
    }
}

private struct LaterButton: View {
    let action: () -> Void

    var body: some View {
        SwiftUI.Button(action: action) {
            Text(NSLocalizedString("Set Up Later", comment: ""))
                .font(.footnote)
                .foregroundColor(.explanation)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
    }
}

private extension Color {
    /// El gris de iOS para lo secundario no llega a 4.5 a 1 sobre blanco, y aquí es lo que explica qué hacer.
    static var explanation: Color { .primary.opacity(0.7) }

    /// La letra de un botón lleno. El color del botón lo elige cada quien en Temas, y sobre el dorado o el turquesa el blanco no se lee.
    static var onAccent: Color { Color(uiColor: UIColor.altPrimary.readableText) }
}

private struct WelcomeStep: View {
    let onNext: () -> Void
    @State private var isBreathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        StepLayout {
            Image(uiImage: UIImage(named: "AppIcon") ?? UIImage(named: "AppIcon60x60") ?? UIImage(systemName: "app.fill")!)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 96, height: 96)
                .cornerRadius(22)
                .shadow(color: Color.black.opacity(0.15), radius: 8, x: 0, y: 4)
                .scaleEffect(isBreathing ? 1.05 : 1.0)
                .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: isBreathing)
                .onAppear { isBreathing = !reduceMotion }
                .accessibilityHidden(true)

            StepTitle(
                title: NSLocalizedString("Welcome to AleStore", comment: ""),
                explanation: NSLocalizedString("Sideload and refresh apps directly on your device, untethered from a computer.", comment: "")
            )

            VStack(alignment: .leading, spacing: 18) {
                featureRow(
                    icon: "arrow.triangle.2.circlepath",
                    color: .blue,
                    title: NSLocalizedString("On-Device Sideloading", comment: ""),
                    description: NSLocalizedString("Install and refresh apps using an on-device local loopback VPN tunnel.", comment: "")
                )

                featureRow(
                    icon: "doc.badge.gearshape",
                    color: .orange,
                    title: NSLocalizedString("Device Pairing", comment: ""),
                    description: String(
                        format: NSLocalizedString("A one-time pairing file connects AleStore to %@ device services.", comment: ""),
                        ProcessInfo.processInfo.platformName
                    )
                )

                featureRow(
                    icon: "person.crop.circle.badge.checkmark",
                    color: .green,
                    title: NSLocalizedString("Personal Signing", comment: ""),
                    description: NSLocalizedString("Use your own Apple ID to sign apps with standard development certificates.", comment: "")
                )
            }
            .frame(maxWidth: 420)
            .padding(.horizontal, 28)
            .padding(.top, 12)
        } actions: {
            StepButton(title: NSLocalizedString("Get Started", comment: ""), action: onNext)
        }
    }

    private func featureRow(icon: String, color: Color, title: String, description: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundColor(color)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(description)
                    .font(.footnote)
                    .foregroundColor(.explanation)
            }
        }
    }
}

private struct PairingFileStep: View {
    let onNext: () -> Void
    @State private var hasPairingFile = PairingFileManager.shared.hasPairingFile()
    @State private var isShowingFilePicker = false
    @State private var errorMessage: String? = nil

    private let contentTypes: [UTType] = PairingFileManager.supportedContentTypes

    var body: some View {
        StepLayout {
            Image(systemName: hasPairingFile ? "checkmark.seal.fill" : "doc.badge.gearshape.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 80, height: 80)
                .foregroundColor(hasPairingFile ? .green : .accentColor)
                .animation(.easeInOut, value: hasPairingFile)
                .accessibilityHidden(true)

            StepTitle(
                title: NSLocalizedString("Pairing File", comment: ""),
                explanation: String(
                    format: NSLocalizedString("AleStore uses a pairing file (.mobiledevicepairing or .plist) generated by your computer to talk to %@ device services.", comment: ""),
                    ProcessInfo.processInfo.platformName
                )
            )

            if hasPairingFile {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .accessibilityHidden(true)
                    Text(NSLocalizedString("Pairing file detected and loaded.", comment: ""))
                        .font(.footnote)
                        .foregroundColor(.explanation)
                }
                .padding(.vertical, 4)
            }

            VStack(spacing: 12) {
                #if !os(tvOS)
                    SwiftUI.Button(action: { isShowingFilePicker = true }) {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.down")
                            Text(hasPairingFile
                                ? NSLocalizedString("Choose Different File", comment: "")
                                : NSLocalizedString("Select Pairing File", comment: ""))
                        }
                        .font(.headline)
                        .foregroundColor(.accentColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(.ultraThinMaterial)
                        .cornerRadius(12)
                    }

                    SwiftUI.Button(action: {
                        UIApplication.shared.open(AppConstants.URLs.pairingDocumentation)
                    }) {
                        Text(NSLocalizedString("How do I get a pairing file?", comment: ""))
                            .font(.footnote)
                            .foregroundColor(.accentColor)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                #endif

                if let errorMessage { StepError(reason: errorMessage) }
            }
            .frame(maxWidth: 420)
            .padding(.horizontal, 32)
        } actions: {
            StepButton(title: NSLocalizedString("Continue", comment: ""), isReady: hasPairingFile, action: onNext)
            if !hasPairingFile { LaterButton(action: onNext) }
        }
        #if !os(tvOS)
        .fileImporter(
            isPresented: $isShowingFilePicker,
            allowedContentTypes: contentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                guard let url = urls.first else { return }
                do {
                    try PairingFileManager.shared.importPairingFile(from: url)
                    hasPairingFile = true
                    errorMessage = nil
                    onNext()
                } catch {
                    errorMessage = error.localizedDescription
                }
            case let .failure(error):
                errorMessage = error.localizedDescription
            }
        }
        #endif
    }
}

private struct LocalDevVPNStep: View {
    let onNext: () -> Void
    @State private var isConnected = false
    @State private var errorMessage: String? = nil

    @State private var tunnelURL: URL? = nil

    private let appStoreURL = URL(string: "https://apps.apple.com/app/wireguard/id1441195209")!

    var body: some View {
        StepLayout {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "network")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 80, height: 80)
                    .foregroundColor(.accentColor)

                if isConnected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24))
                        .foregroundColor(.green)
                    #if !os(tvOS)
                        .background(Circle().fill(Color(.systemBackground)))
                    #else
                        .background(Circle().fill(Color.black))
                    #endif
                        .offset(x: 4, y: 4)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.easeInOut, value: isConnected)
            .accessibilityHidden(true)

            StepTitle(
                title: NSLocalizedString("Local VPN", comment: ""),
                explanation: NSLocalizedString("AleStore talks to this iPhone through a tunnel that never leaves it. Get WireGuard, add the tunnel and turn it on. If you already have one called Loopback or SideStore, turn that one on.", comment: "")
            )

            if isConnected {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .accessibilityHidden(true)
                    Text(NSLocalizedString("The tunnel is on.", comment: ""))
                        .font(.footnote)
                        .foregroundColor(.explanation)
                }
                .padding(.vertical, 4)
            }

            VStack(spacing: 12) {
                if !isConnected {
                    SwiftUI.Button(action: verifyVPN) {
                        HStack(spacing: 8) {
                            Image(systemName: "bolt.horizontal.fill")
                            Text(NSLocalizedString("Verify VPN", comment: ""))
                        }
                        .font(.headline)
                        .foregroundColor(.accentColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(.ultraThinMaterial)
                        .cornerRadius(12)
                    }
                }

                #if !os(tvOS)
                if !isConnected {
                    LinkRow {
                        SwiftUI.Button(action: { UIApplication.shared.open(appStoreURL) }) {
                            SwiftUI.Label(NSLocalizedString("Get WireGuard", comment: ""), systemImage: "arrow.down.app")
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        SwiftUI.Button(action: { tunnelURL = Bundle.main.url(forResource: "SideStore", withExtension: "conf") }) {
                            SwiftUI.Label(NSLocalizedString("Add the tunnel", comment: ""), systemImage: "square.and.arrow.up")
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.accentColor)
                }
                #endif

                if let errorMessage { StepError(reason: errorMessage) }
            }
            .frame(maxWidth: 420)
            .padding(.horizontal, 32)
        } actions: {
            StepButton(title: NSLocalizedString("Continue", comment: ""), isReady: isConnected, action: onNext)
            LaterButton(action: onNext)
        }
        #if !os(tvOS)
        .sheet(isPresented: Binding(get: { tunnelURL != nil }, set: { if !$0 { tunnelURL = nil } })) {
            if let tunnelURL {
                ActivityViewController(activityItems: [tunnelURL])
            }
        }
        #endif
        .onAppear {
            checkStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            checkStatus()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                checkStatus()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                checkStatus()
            }
        }
    }

    private func checkStatus() {
        let interfaces = Minimuxer.shared.network.activeInterfaces
        let hasVpnTunnel = interfaces.contains { info in
            info.name.lowercased().hasPrefix("utun") && info.ip.hasPrefix("10.7.")
        }

        if hasVpnTunnel {
            isConnected = true
            errorMessage = nil
            return
        }

        let targetIp = ConnectionConfig.shared.tunnelPeerIp ?? "10.7.0.1"
        if !targetIp.isEmpty, Minimuxer.shared.core.testDeviceConnection(ifaddr: targetIp, timeout: 200) {
            isConnected = true
            errorMessage = nil
        } else {
            isConnected = false
        }
    }

    private func verifyVPN() {
        checkStatus()
        if isConnected {
            errorMessage = nil
            return
        }

        errorMessage = NSLocalizedString("The tunnel is off. Turn it on in WireGuard and come back.", comment: "")
    }
}

private struct AppleIDStep: View {
    let onNext: () -> Void
    @State private var isAuthenticated = AuthManager.shared.isAuthenticated
    @State private var isSigningIn = false
    @State private var errorMessage: String? = nil

    var body: some View {
        StepLayout {
            Image(systemName: isAuthenticated ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 80, height: 80)
                .foregroundColor(isAuthenticated ? .green : .accentColor)
                .animation(.easeInOut, value: isAuthenticated)
                .accessibilityHidden(true)

            StepTitle(
                title: NSLocalizedString("Apple ID", comment: ""),
                explanation: NSLocalizedString("AleStore requires an Apple ID to create development certificates and provisioning profiles for signing apps.", comment: "")
            )

            if isAuthenticated {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                        .accessibilityHidden(true)
                    Text(AuthManager.shared.currentAppleID ?? NSLocalizedString("Signed in", comment: ""))
                        .font(.footnote)
                        .foregroundColor(.explanation)
                }
                .padding(.vertical, 8)
            } else {
                SwiftUI.Button(action: {
                    Task {
                        isSigningIn = true
                        errorMessage = nil
                        defer { isSigningIn = false }

                        do {
                            _ = try await AuthManager.shared.signIn(
                                presentingViewController: UIApplication.shared.topViewController(),
                                skipResign: true,
                                skipHowTos: true
                            )
                            isAuthenticated = true
                            onNext()
                        } catch {
                            if !(error is CancellationError) {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                }) {
                    HStack(spacing: 8) {
                        if isSigningIn {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .onAccent))
                                .padding(.trailing, 4)
                        } else {
                            Image(systemName: "key.fill")
                        }
                        Text(NSLocalizedString("Sign In with Apple ID", comment: ""))
                    }
                    .font(.headline)
                    .foregroundColor(.onAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.accentColor)
                    .cornerRadius(12)
                }
                .disabled(isSigningIn)
                .frame(maxWidth: 420)
                .padding(.horizontal, 32)

                if let errorMessage { StepError(reason: errorMessage) }
            }
        } actions: {
            StepButton(title: NSLocalizedString("Continue", comment: ""), isReady: isAuthenticated, action: onNext)
            LaterButton(action: onNext)
                .disabled(isSigningIn)
        }
    }
}

private struct CompleteStep: View {
    let onFinish: () -> Void

    private var hasPairingFile: Bool {
        PairingFileManager.shared.hasPairingFile()
    }

    private var isAuthenticated: Bool {
        AuthManager.shared.isAuthenticated
    }

    var body: some View {
        StepLayout {
            Image(systemName: hasPairingFile ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 80, height: 80)
                .foregroundColor(hasPairingFile ? .green : .orange)
                .accessibilityHidden(true)

            StepTitle(
                title: hasPairingFile
                    ? NSLocalizedString("You're All Set!", comment: "")
                    : NSLocalizedString("Setup Incomplete", comment: ""),
                explanation: hasPairingFile
                    ? NSLocalizedString("AleStore setup is complete. You can now install and refresh apps.", comment: "")
                    : NSLocalizedString("You can enter AleStore, but a pairing file is required before you can install or refresh apps.", comment: "")
            )

            VStack(spacing: 12) {
                summaryRow(
                    title: NSLocalizedString("Pairing File", comment: ""),
                    isConfigured: hasPairingFile,
                    warning: NSLocalizedString("Required before installing or refreshing apps", comment: "")
                )

                Divider()

                summaryRow(
                    title: NSLocalizedString("Apple ID", comment: ""),
                    isConfigured: isAuthenticated,
                    warning: NSLocalizedString("Can be added anytime in Settings", comment: "")
                )
            }
            .padding(16)
            .background(.ultraThinMaterial)
            .cornerRadius(16)
            .frame(maxWidth: 420)
            .padding(.horizontal, 24)
        } actions: {
            StepButton(title: NSLocalizedString("Open AleStore", comment: ""), action: onFinish)
        }
    }

    private func summaryRow(title: String, isConfigured: Bool, warning: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: isConfigured ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundColor(isConfigured ? .green : .orange)
                .font(.system(size: 20))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.semibold)

                // el color lo lleva el ícono: en letra chica, el verde y el naranja no se leen sobre un fondo claro
                Text(isConfigured ? NSLocalizedString("Configured", comment: "") : NSLocalizedString("Not Configured", comment: ""))
                    .font(.footnote.weight(.medium))

                if !isConfigured {
                    Text(warning)
                        .font(.footnote)
                        .foregroundColor(.explanation)
                }
            }

            Spacer()
        }
        .padding(.vertical, 2)
    }
}
