#if ORDEN_CODE
    import SwiftUI

    /// The connection's details, one tap from the home screen: the proof the VPN came up with, the address sites see, and
    /// the last receipts. With the VPN off there is nothing to tell.
    struct DetailsScreen: View {
        let state: TunnelState
        let status: CoreStatus
        let own: Addresses.Seen?
        let seen: Addresses.Seen?
        let onLog: () -> Void

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHead(L("details_title"), caption: nil)
                    if case .on(let proof, _, _) = state {
                        ConnectedDetails(proof: proof, status: status, own: own, seen: seen, onLog: onLog)
                    } else {
                        EmptyNote(text: L("state_off"))
                    }
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 20).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private struct ConnectedDetails: View {
        let proof: Proof
        let status: CoreStatus
        let own: Addresses.Seen?
        let seen: Addresses.Seen?
        let onLog: () -> Void
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                // The small page tried after a failed proof brings no bytes to speak of: then there is no ticket.
                if proof.bytes > 0 {
                    Ticket(
                        head: L("proof_head"), bytes: proof.bytes, ms: proof.ms, firstByteMs: proof.firstByteMs, rail: proof.rail, host: route)
                }
                if seen != nil || own != nil { addresses }
                receipts
            }
        }

        /// The path the proof came by, as the catalogue names it.
        private var route: String {
            guard let i = status.paths.firstIndex(where: { $0.id == proof.path }) else { return L("tab_paths") }
            return status.paths[i].label ?? L("path_n", i + 1)
        }

        private var addresses: some View {
            VStack(alignment: .leading, spacing: 12) {
                if let seen { address(L("address_seen"), seen) }
                if let own { address(L("address_own"), own) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel()
        }

        private func address(_ title: String, _ a: Addresses.Seen) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                WholeWords(title, .caption).foregroundStyle(Palette.onSurfaceVariant)
                let country = Fmt.uiLocale.localizedString(forRegionCode: a.country)
                Group {
                    // At the accessibility sizes the country has a line of its own, and its name stays whole.
                    if typeSize.isAccessibilitySize {
                        Text(a.ip).fv(.metric)
                        if let country { WholeWords(country, .metric) }
                    } else {
                        Text([a.ip, country].compactMap { $0 }.joined(separator: " · ")).fv(.metric)
                    }
                }
                .foregroundStyle(Palette.onSurface).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }

        private var receipts: some View {
            VStack(alignment: .leading, spacing: 8) {
                SectionHead(L("receipts_last"))
                if status.recent.isEmpty {
                    EmptyNote(text: L("receipts_none"))
                } else {
                    ReceiptList(receipts: Array(status.recent.suffix(3).reversed()), status: status)
                    Button(action: onLog) {
                        HStack(spacing: 6) {
                            WholeWords(L("receipts_all"), .label)
                            Image(systemName: "chevron.right").symbolFont(12, .semibold).accessibilityHidden(true)
                        }
                        .foregroundStyle(Palette.primary).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
#endif
