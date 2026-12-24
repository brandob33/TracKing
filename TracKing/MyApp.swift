import SwiftUI
import SwiftData
import FirebaseCore
import FirebaseAppCheck
import FirebaseAuth
import GoogleSignIn

@main struct MyApp: App {
    /// Push notifications for chat: Apple's device token, Firebase Messaging, and taps.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // App Check proves requests come from the real app, so no one else can spend the
        // Gemini budget. It has to be set before Firebase starts.
        #if DEBUG
        // Debug builds print a token to the Xcode console; add it in the Firebase console under
        // App Check > Apps > Manage debug tokens.
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        #else
        AppCheck.setAppCheckProviderFactory(AppAttestProviderFactory())
        #endif

        // Reads GoogleService-Info.plist. Firestore keeps an offline copy by default, so
        // times logged at a track with no signal sync once the phone is back online.
        FirebaseApp.configure()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                // Invite links (trackingreps.com/join) wait until the join screen can use them.
                // Firebase's phone check and Google's sign-in sheet hand their results back through the app's URL scheme.
                .onOpenURL { url in
                    if let invite = InviteLink.parse(url) {
                        InviteLink.savePending(invite)
                    } else if !Auth.auth().canHandle(url) {
                        GIDSignIn.sharedInstance.handle(url)
                    }
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL, let invite = InviteLink.parse(url) {
                        InviteLink.savePending(invite)
                    }
                }
        }
        .modelContainer(for: SampleData.modelTypes)
    }
}
