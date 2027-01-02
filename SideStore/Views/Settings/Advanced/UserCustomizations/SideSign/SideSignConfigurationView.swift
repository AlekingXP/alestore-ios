//
//  SideSignConfigurationView.swift
//  SideStore
//
//  Created by Magesh K on 11/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import UniformTypeIdentifiers
import SideSign

private extension Color {
    static let settingsRowBackground = Color.white.opacity(0.15)
    static let settingsDivider = Color.white.opacity(0.15)
}

@MainActor
class SideSignConfigurationViewModel: ObservableObject {
    @Published var grandSlamService: String = ""
    @Published var grandSlamHeaderVersion: String = ""
    @Published var grandSlamAuthApp: String = ""
    @Published var grandSlamUserAgent: String = ""

    @Published var appleAuthAppIDKey: String = ""
    @Published var appleAuthUserAgent: String = ""

    @Published var developerServicesClientID: String = ""
    @Published var developerServicesProtocolVersion: String = ""
    @Published var developerServicesServicesProtocolVersion: String = ""
    @Published var developerServicesUserAgent: String = ""

    @Published var isLoading: Bool = false
    @Published var viewMode: Int = 0 // 0 = Interactive, 1 = Raw JSON
    @Published var rawEditableJSON: String = ""

    init() {
        Task {
            await loadData()
        }
    }

    func loadData() async {
        let headers = await SideSignConfigManager.shared.loadConfig()
        applyHeadersToState(headers)
        updateRawEditableJSON()
    }

    private func applyHeadersToState(_ headers: SideSignHeaders) {
        grandSlamService = headers.grandSlam.service
        grandSlamHeaderVersion = headers.grandSlam.headerVersion
        grandSlamAuthApp = headers.grandSlam.authApp
        grandSlamUserAgent = headers.grandSlam.userAgent

        appleAuthAppIDKey = headers.appleAuth.appIDKey
        appleAuthUserAgent = headers.appleAuth.userAgent

        developerServicesClientID = headers.developerServices.clientID
        developerServicesProtocolVersion = headers.developerServices.protocolVersion
        developerServicesServicesProtocolVersion = headers.developerServices.servicesProtocolVersion
        developerServicesUserAgent = headers.developerServices.userAgent
    }

    private func buildHeadersFromState() -> SideSignHeaders {
        SideSignHeaders(
            grandSlam: SideSignHeaders.GrandSlam(
                service: grandSlamService.isEmpty ? Constants.GrandSlam.service : grandSlamService,
                headerVersion: grandSlamHeaderVersion.isEmpty ? Constants.GrandSlam.headerVersion : grandSlamHeaderVersion,
                authApp: grandSlamAuthApp.isEmpty ? Constants.GrandSlam.authApp : grandSlamAuthApp,
                userAgent: grandSlamUserAgent.isEmpty ? Constants.GrandSlam.userAgent : grandSlamUserAgent
            ),
            appleAuth: SideSignHeaders.AppleAuth(
                appIDKey: appleAuthAppIDKey.isEmpty ? Constants.AppleAuth.appIDKey : appleAuthAppIDKey,
                userAgent: appleAuthUserAgent.isEmpty ? Constants.AppleAuth.userAgent : appleAuthUserAgent
            ),
            developerServices: SideSignHeaders.DeveloperServices(
                clientID: developerServicesClientID.isEmpty ? Constants.DeveloperServices.clientID : developerServicesClientID,
                protocolVersion: developerServicesProtocolVersion.isEmpty ? Constants.DeveloperServices.protocolVersion : developerServicesProtocolVersion,
                servicesProtocolVersion: developerServicesServicesProtocolVersion.isEmpty ? Constants.DeveloperServices.servicesProtocolVersion : developerServicesServicesProtocolVersion,
                userAgent: developerServicesUserAgent.isEmpty ? Constants.DeveloperServices.userAgent : developerServicesUserAgent
            )
        )
    }

    func updateRawEditableJSON() {
        let headers = buildHeadersFromState()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(headers),
           let str = String(data: data, encoding: .utf8) {
            rawEditableJSON = str
        }
    }

    func save() async {
        let headers = buildHeadersFromState()
        await SideSignConfigManager.shared.saveConfig(headers)
        updateRawEditableJSON()
        showToast(text: NSLocalizedString("Saved SideSign headers successfully.", comment: ""))
    }

    func saveRawJSON() async {
        guard let data = rawEditableJSON.data(using: .utf8) else {
            showToast(text: NSLocalizedString("The JSON couldn't be saved.", comment: ""), detailText: NSLocalizedString("It has characters that can't be written as UTF-8.", comment: ""))
            return
        }

        do {
            let headers = try JSONDecoder().decode(SideSignHeaders.self, from: data)
            applyHeadersToState(headers)
            await SideSignConfigManager.shared.saveConfig(headers)
            showToast(text: NSLocalizedString("Saved SideSign headers successfully.", comment: ""))
        } catch {
            debugLog("[SideSignConfiguration] Invalid JSON: \(error)")
            showToast(text: NSLocalizedString("The JSON couldn't be saved.", comment: ""), detailText: NSLocalizedString("A field is missing or something is badly written. Reset to Defaults shows how it should look.", comment: ""))
        }
    }

    func reset() async {
        let headers = SideSignConfigManager.shared.resetToDefaults()
        applyHeadersToState(headers)
        updateRawEditableJSON()
        showToast(text: NSLocalizedString("The SideSign headers are back to their defaults.", comment: ""))
    }

    func importJSON(url: URL) async {
        isLoading = true
        defer { isLoading = false }

        do {
            let gotAccess = url.startAccessingSecurityScopedResource()
            defer {
                if gotAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            let headers = try await SideSignConfigManager.shared.importFromFile(url: url)
            applyHeadersToState(headers)
            updateRawEditableJSON()
            showToast(text: NSLocalizedString("The configuration was imported.", comment: ""), detailText: url.lastPathComponent)
        } catch {
            showToast(text: NSLocalizedString("The configuration couldn't be imported.", comment: ""), error: error)
        }
    }

    func exportJSON() async -> URL? {
        guard let data = await SideSignConfigManager.shared.exportConfigData() else { return nil }
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("sidesign-config.json")
        do {
            try data.write(to: tempURL, options: .atomic)
            return tempURL
        } catch {
            showToast(text: NSLocalizedString("The configuration couldn't be exported.", comment: ""), error: error)
            return nil
        }
    }

    func showToast(text: String, detailText: String? = nil, error: Error? = nil) {
        let toast: ToastView
        if let error = error {
            toast = ToastView(error: (error as NSError).withLocalizedTitle(text), opensLog: true)
        } else {
            toast = ToastView(text: text, detailText: detailText)
        }

        let keyWindow = UIApplication.shared.alt_keyWindow
        if let rootVC = keyWindow?.rootViewController {
            let presentingVC = rootVC.presentedViewController ?? rootVC
            toast.show(in: presentingVC)
        }
    }
}

struct SideSignConfigurationView: View {
    @StateObject private var viewModel = SideSignConfigurationViewModel()
    @State private var showingResetAlert = false
    @State private var showingFileImporter = false
    @State private var exportURL: URL? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Picker("View Mode", selection: $viewModel.viewMode) {
                    Text("Interactive").tag(0)
                    Text("Raw JSON").tag(1)
                }
                .pickerStyle(.segmented)
                .environment(\.colorScheme, .dark) // de día, la opción sin elegir salía en negro sobre el morado
                .padding(.horizontal, 16)
                .padding(.top, 4)

                if viewModel.viewMode == 0 {
                    // SECTION 1: GRANDSLAM AUTH (gsa.apple.com)
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader("GRANDSLAM AUTH (GSA)")

                        VStack(spacing: 0) {
                            headerFieldRow(
                                title: "Service",
                                headerKey: "svct",
                                text: $viewModel.grandSlamService,
                                placeholder: Constants.GrandSlam.service
                            )

                            divider

                            headerFieldRow(
                                title: "Header Version",
                                headerKey: "Header: Version",
                                text: $viewModel.grandSlamHeaderVersion,
                                placeholder: Constants.GrandSlam.headerVersion
                            )

                            divider

                            headerFieldRow(
                                title: "Auth App",
                                headerKey: "X-Apple-App-Info",
                                text: $viewModel.grandSlamAuthApp,
                                placeholder: Constants.GrandSlam.authApp
                            )

                            divider

                            headerFieldRow(
                                title: "User Agent",
                                headerKey: "User-Agent",
                                text: $viewModel.grandSlamUserAgent,
                                placeholder: Constants.GrandSlam.userAgent,
                                isMultiline: true
                            )
                        }
                        .background(Color.settingsRowBackground)
                        .cornerRadius(14)
                    }

                    // SECTION 2: APPLE AUTH (idmsa.apple.com)
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader("APPLE AUTH (IDMSA)")

                        VStack(spacing: 0) {
                            headerFieldRow(
                                title: "App ID Key",
                                headerKey: "appIdKey",
                                text: $viewModel.appleAuthAppIDKey,
                                placeholder: Constants.AppleAuth.appIDKey,
                                isMultiline: true
                            )

                            divider

                            headerFieldRow(
                                title: "User Agent",
                                headerKey: "User-Agent",
                                text: $viewModel.appleAuthUserAgent,
                                placeholder: Constants.AppleAuth.userAgent,
                                isMultiline: true
                            )
                        }
                        .background(Color.settingsRowBackground)
                        .cornerRadius(14)
                    }

                    // SECTION 3: DEVELOPER SERVICES (developerservices2.apple.com)
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader("DEVELOPER SERVICES")

                        VStack(spacing: 0) {
                            headerFieldRow(
                                title: "Client ID",
                                headerKey: "clientId",
                                text: $viewModel.developerServicesClientID,
                                placeholder: Constants.DeveloperServices.clientID
                            )

                            divider

                            headerFieldRow(
                                title: "Protocol Version",
                                headerKey: "protocolVersion",
                                text: $viewModel.developerServicesProtocolVersion,
                                placeholder: Constants.DeveloperServices.protocolVersion
                            )

                            divider

                            headerFieldRow(
                                title: "Services Version",
                                headerKey: "servicesProtocolVersion",
                                text: $viewModel.developerServicesServicesProtocolVersion,
                                placeholder: Constants.DeveloperServices.servicesProtocolVersion
                            )

                            divider

                            headerFieldRow(
                                title: "User Agent",
                                headerKey: "User-Agent",
                                text: $viewModel.developerServicesUserAgent,
                                placeholder: Constants.DeveloperServices.userAgent
                            )
                        }
                        .background(Color.settingsRowBackground)
                        .cornerRadius(14)
                    }

                    // SAVE OVERRIDES BUTTON
                    SwiftUI.Button {
                        Task {
                            await viewModel.save()
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Label("Save Overrides", systemImage: "checkmark.circle.fill")
                                .font(.body.weight(.bold))
                                .foregroundColor(.morado)
                            Spacer()
                        }
                        .frame(minHeight: 50)
                        .background(Color.white)
                        .cornerRadius(14)
                    }
                } else {
                    // RAW JSON VIEW
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader("RAW CONFIGURATION JSON")

                        VStack(spacing: 12) {
                            TextEditor(text: $viewModel.rawEditableJSON)
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundColor(.white)
                                .frame(minHeight: 320)
                                .padding(8)
                                .aspectoDeEscribir()
                                .cornerRadius(10)
                                .accessibilityLabel(Text("RAW CONFIGURATION JSON"))

                            SwiftUI.Button {
                                Task {
                                    await viewModel.saveRawJSON()
                                }
                            } label: {
                                HStack {
                                    Spacer()
                                    Label("Save Raw JSON", systemImage: "square.and.arrow.down.fill")
                                        .font(.callout.weight(.bold))
                                        .foregroundColor(.morado)
                                    Spacer()
                                }
                                .frame(minHeight: 48)
                                .background(Color.white)
                                .cornerRadius(12)
                            }
                            .disabled(viewModel.rawEditableJSON.isEmpty)
                        }
                        .padding(16)
                        .background(Color.settingsRowBackground)
                        .cornerRadius(14)
                    }
                }

                // SECTION: ACTIONS
                VStack(alignment: .leading, spacing: 8) {
                    sectionHeader("ACTIONS")

                    VStack(spacing: 0) {
                        SwiftUI.Button {
                            #if !os(tvOS)
                            showingFileImporter = true
                            #else
                            if let topVC = UIApplication.shared.topViewController() {
                                TVWebFileTransferManager.shared.startImport(
                                    acceptedExtensions: ["json"],
                                    title: NSLocalizedString("Import Config JSON", comment: ""),
                                    presentingVC: topVC
                                ) { fileURL in
                                    guard let fileURL = fileURL else { return }
                                    Task {
                                        await viewModel.importJSON(url: fileURL)
                                    }
                                }
                            }
                            #endif
                        } label: {
                            HStack {
                                Label("Import Config JSON", systemImage: "square.and.arrow.down")
                                    .font(.callout.weight(.bold))
                                    .foregroundColor(.white)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundColor(.apoyo)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 50)
                        }

                        divider

                        SwiftUI.Button {
                            Task {
                                if let url = await viewModel.exportJSON() {
                                    exportURL = url
                                }
                            }
                        } label: {
                            HStack {
                                Label("Export Config JSON", systemImage: "square.and.arrow.up")
                                    .font(.callout.weight(.bold))
                                    .foregroundColor(.white)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundColor(.apoyo)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 50)
                        }

                        divider

                        SwiftUI.Button(role: .destructive) {
                            showingResetAlert = true
                        } label: {
                            HStack {
                                Label("Reset to Defaults", systemImage: "arrow.circlepath")
                                    .font(.callout.weight(.bold))
                                    .foregroundColor(.mal)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 50)
                        }
                        .alert("Reset to Defaults?", isPresented: $showingResetAlert) {
                            SwiftUI.Button("Reset", role: .destructive) {
                                Task {
                                    await viewModel.reset()
                                }
                            }
                            SwiftUI.Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("This will restore the SideSign headers to their default recommended values.")
                        }
                    }
                    .background(Color.settingsRowBackground)
                    .cornerRadius(14)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color(uiColor: .settingsBackground).ignoresSafeArea())
        .navigationTitle("SideSign Config")
        #if !os(tvOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .overlay(
            Group {
                if viewModel.isLoading {
                    ProgressView()
                        .padding()
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.settingsRowBackground))
                        .shadow(radius: 10)
                }
            }
        )
        #if !os(tvOS)
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    Task {
                        await viewModel.importJSON(url: url)
                    }
                }
            case .failure(let error):
                viewModel.showToast(text: NSLocalizedString("The configuration couldn't be imported.", comment: ""), error: error)
            }
        }
        #endif
        .sheet(isPresented: Binding<Bool>(
            get: { exportURL != nil },
            set: { if !$0 { exportURL = nil } }
        )) {
            if let url = exportURL {
                ActivityViewController(activityItems: [url])
            }
        }
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundColor(.apoyo)
            .padding(.horizontal, 16)
            .accessibilityAddTraits(.isHeader)
    }

    private func headerFieldRow(
        title: LocalizedStringKey,
        headerKey: String,
        text: Binding<String>,
        placeholder: String,
        isMultiline: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FilaDeFirma {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.white)
            } derecha: {
                Text(headerKey)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.apoyo)
            }

            if isMultiline {
                #if !os(tvOS)
                TextEditor(text: text)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundColor(.white)
                    .frame(minHeight: 64)
                    .padding(6)
                    .aspectoDeEscribir()
                    .cornerRadius(8)
                    .accessibilityLabel(Text(title))
                #else
                TextField(placeholder, text: text)
                    .font(.system(.footnote, design: .monospaced))
                    .padding(8)
                    .aspectoDeEscribir()
                    .cornerRadius(8)
                    .accessibilityLabel(Text(title))
                #endif
            } else {
                TextField(placeholder, text: text)
                    .font(.system(.footnote, design: .monospaced))
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .padding(8)
                    .frame(minHeight: 44)
                    .aspectoDeEscribir()
                    .cornerRadius(8)
                    .accessibilityLabel(Text(title))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.settingsDivider)
            .frame(height: 0.5)
            .padding(.horizontal, 16)
    }
}
