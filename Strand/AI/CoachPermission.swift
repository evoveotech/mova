import SwiftUI

extension View {
    /// Asks the one-time question before anything goes to Apple's private servers. `active` keeps a screen
    /// with a sheet over it from asking at the same time as the sheet.
    func asksForPrivateServers(_ coach: AICoachEngine, active: Bool = true) -> some View {
        alert(CoachCopy.privateServersTitle,
              isPresented: Binding(get: { active && coach.privateServersRequest != nil },
                                   set: { if !$0, active { coach.privateServersRequest = nil } })) {
            Button("Allow") { coach.allowPrivateServers() }
            Button("Not now", role: .cancel) { coach.privateServersRequest = nil }
        } message: {
            Text(coach.copy.privateServersQuestion)
        }
    }
}
