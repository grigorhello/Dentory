import Foundation
import Testing
@testable import Dentory

@MainActor
struct SessionStoreTests {
    @Test func restoresAStoredSession() async {
        let store = SessionStore(auth: FakeAuthService(storedSession: .demo))
        #expect(store.state == .restoring)
        await store.restore()
        #expect(store.state == .signedIn(.demo))
        #expect(store.session?.clinicName == "Smile Dental")
    }

    /// MS-147: analytics knows the member once signed in, follows a changed role, and forgets them on sign out.
    @Test func analyticsFollowsTheMember() async {
        let auth = FakeAuthService(storedSession: .demo)
        let analytics = SpyAnalytics()
        let store = SessionStore(auth: auth, analytics: analytics)
        await store.restore()
        #expect(analytics.identified == [.demo])
        auth.storedSession = .demo(role: .staff)
        await store.revalidate()
        #expect(analytics.identified == [.demo, .demo(role: .staff)])
        await store.signOut()
        #expect(analytics.resetCount == 1)
        #expect(analytics.events.isEmpty, "Signing in and out is not an event here; Sign in sends its own")
    }

    /// MS-147 review: another member signed in over this one (an invitation or a password reset link) starts a new
    /// identity, so their events never count as the previous member's; the same member with a new role keeps theirs.
    @Test func anotherMembersSessionStartsANewIdentity() async {
        let auth = FakeAuthService(storedSession: .demo)
        let analytics = SpyAnalytics()
        let store = SessionStore(auth: auth, analytics: analytics)
        await store.restore()
        auth.storedSession = .demo(role: .staff)
        await store.revalidate()
        let joining = Session(
            userID: UUID(uuidString: "00000000-0000-4000-8000-0000000000b2") ?? UUID(), email: "dana@smiledental.ca",
            fullName: "Dana Lee", clinicID: Session.demo.clinicID, clinicName: "Smile Dental", role: .staff,
            currency: "USD", timeZone: "America/New_York"
        )
        auth.signInResult = .success(joining)
        #expect(await store.signIn(email: "dana@smiledental.ca", password: "hunter2hunter2"))
        let sarah = Session.demo.userID
        #expect(analytics.log == ["identify \(sarah)", "identify \(sarah)", "reset", "identify \(joining.userID)"])
    }

    @Test func noStoredSessionMeansSignedOut() async {
        let store = SessionStore(auth: FakeAuthService(storedSession: nil))
        await store.restore()
        #expect(store.state == .signedOut)
        #expect(store.lastError == nil)
    }

    @Test func aFailedRestoreSignsOutAndKeepsTheError() async {
        let auth = FakeAuthService()
        auth.restoreError = AppError.network
        let store = SessionStore(auth: auth)
        await store.restore()
        #expect(store.state == .signedOut)
        #expect(store.lastError == .network)
    }

    @Test func aRevokedMembershipSignsOutAndRemembersWhy() async {
        let auth = FakeAuthService(storedSession: .demo)
        auth.restoreError = AppError.forbidden
        let store = SessionStore(auth: auth)
        await store.restore()
        #expect(store.state == .signedOut)
        #expect(store.accessWasRevoked)
        store.acknowledgeRevokedAccess()
        #expect(!store.accessWasRevoked)
    }

    @Test func aUserWithoutAClinicResumesSignUp() async {
        let account = Account(userID: UUID(), email: "owner@newclinic.ca", fullName: "Sarah")
        let auth = FakeAuthService()
        auth.storedAccount = account
        let store = SessionStore(auth: auth)
        await store.restore()
        #expect(store.state == .needsClinic(account))
        #expect(!store.accessWasRevoked)
    }

    @Test func signInAndOut() async {
        let auth = FakeAuthService()
        let store = SessionStore(auth: auth, state: .signedOut)
        #expect(await store.signIn(email: "michael@smiledental.test", password: "hunter2hunter2"))
        #expect(store.state == .signedIn(.demo))
        #expect(auth.signIns.count == 1)
        await store.signOut()
        #expect(store.state == .signedOut)
        #expect(auth.signOutCount == 1)
    }

    /// MS-111: signing in to an account that never made its clinic resumes admin sign-up, not a revoked-access toast.
    @Test func signingInWithoutAClinicResumesSignUp() async {
        let account = Account(userID: UUID(), email: "owner@newclinic.ca", fullName: "Sarah")
        let auth = FakeAuthService()
        auth.signInAccount = account
        let store = SessionStore(auth: auth, state: .signedOut)
        #expect(await store.signIn(email: "owner@newclinic.ca", password: "smiledental"))
        #expect(store.state == .needsClinic(account))
        #expect(store.lastError == nil)
        #expect(!store.accessWasRevoked)
    }

    @Test func aSignUpLandsAtTheClinicStepOrInTheClinic() {
        let account = Account(userID: UUID(), email: "owner@newclinic.ca", fullName: "Sarah")
        let store = SessionStore(auth: FakeAuthService(), state: .signedOut)
        store.didSignUp(.needsClinic(account))
        #expect(store.state == .needsClinic(account))
        store.didSignUp(.signedIn(.demo))
        #expect(store.state == .signedIn(.demo))
    }

    @Test func aRefusedSignInReportsTheError() async {
        let store = SessionStore(auth: FakeAuthService(signInResult: .failure(AppError.forbidden)), state: .signedOut)
        #expect(await store.signIn(email: "x@y.test", password: "nope") == false)
        #expect(store.state == .signedOut)
        #expect(store.lastError == .forbidden)
    }

    /// MS-138: back in the foreground, or after an admin changed their own role, the server's answer wins.
    @Test func revalidatingFollowsARoleChangeAndARemoval() async {
        let auth = FakeAuthService(storedSession: .demo)
        let store = SessionStore(auth: auth, state: .signedIn(.demo))
        auth.storedSession = .demo(role: .staff)
        await store.revalidate()
        #expect(store.state == .signedIn(.demo(role: .staff)), "The new role shows at once")

        auth.restoreError = AppError.network
        await store.revalidate()
        #expect(store.state == .signedIn(.demo(role: .staff)), "Offline, the session stays")

        auth.restoreError = AppError.forbidden
        await store.revalidate()
        #expect(store.state == .signedOut, "Removed from the clinic")
        #expect(store.accessWasRevoked, "Sign in says why")
    }

    /// MS-138: signed out by the server (removed from the clinic, here or at launch), the device keeps nothing of the
    /// clinic: no cached answer and no write waiting for a connection, as Sign out (MS-137).
    @Test func aRemovedMemberLeavesNothingOfTheClinicOnTheDevice() async {
        let cache = InMemoryResponseCache()
        let writes = PendingWriteQueue(store: InMemoryPendingWriteStore())
        let key = CacheKey(method: "TeamRepository.members", clinicID: Session.demo.clinicID)
        func fill() {
            cache.store(["michael@smiledental.ca"], for: key)
            _ = writes.enqueue(function: "stock_adjust", params: [:], key: UUID(), at: Session.demoNow)
        }
        let auth = FakeAuthService(storedSession: .demo)
        let clear = {
            cache.removeAll()
            writes.removeAll()
        }
        let store = SessionStore(auth: auth, state: .signedIn(.demo), clearDevice: clear)
        fill()
        auth.restoreError = AppError.network
        await store.revalidate()
        #expect(writes.count == 1, "Offline, nothing is cleared")

        auth.restoreError = AppError.forbidden
        await store.revalidate()
        #expect(store.state == .signedOut)
        #expect(cache.load([String].self, for: key) == nil)
        #expect(writes.count == 0)

        fill()
        let atLaunch = SessionStore(auth: auth, clearDevice: clear)
        await atLaunch.restore()
        #expect(atLaunch.accessWasRevoked)
        #expect(cache.load([String].self, for: key) == nil && writes.count == 0, "Removed while the app was closed")
    }

    /// MS-138: screens check the member as they load, at most once a minute; a return to the foreground always does.
    @Test func screensCheckTheMemberAtMostOnceAMinute() async {
        let auth = FakeAuthService(storedSession: .demo)
        var clock = Date(timeIntervalSince1970: 1_790_933_260)
        let store = SessionStore(auth: auth, now: { clock })
        await store.restore()
        await store.revalidateIfDue()
        #expect(auth.restoreCount == 1, "Restoring at launch was the check")

        clock += SessionStore.checkInterval
        await store.revalidateIfDue()
        #expect(auth.restoreCount == 2)

        clock += 30
        await store.revalidateIfDue()
        #expect(auth.restoreCount == 2, "Within the minute")
        await store.revalidate()
        #expect(auth.restoreCount == 3, "The return to the foreground checks anyway")

        auth.restoreError = AppError.forbidden
        clock += SessionStore.checkInterval
        await store.revalidateIfDue()
        #expect(store.state == .signedOut, "Removed: signed out as the next screen loads")
    }

    /// MS-138: a check that answers after the member signed out changes nothing.
    @Test func aCheckAnsweringAfterSignOutIsIgnored() async {
        let auth = FakeAuthService(storedSession: .demo(role: .staff))
        auth.restoreDelay = .milliseconds(100)
        let store = SessionStore(auth: auth, state: .signedIn(.demo))
        let check = Task { await store.revalidate() }
        while auth.restoreCount == 0 { await Task.yield() }
        await store.signOut()
        await check.value
        #expect(store.state == .signedOut)
    }

    /// F4: a link that would sign another account in here knows to run Sign out's clean-up first.
    @Test func anotherAccountIsTheOneThatDiffersFromTheDevicesAccount() {
        let auth = FakeAuthService()
        #expect(!SessionStore(auth: auth, state: .signedOut).holdsAnotherAccount(than: "sarah@smiledental.ca"))
        #expect(!SessionStore(auth: auth, state: .restoring).holdsAnotherAccount(than: "sarah@smiledental.ca"))
        let signedIn = SessionStore(auth: auth, state: .signedIn(.demo))
        #expect(signedIn.accountEmail == "sarah@smiledental.ca")
        #expect(!signedIn.holdsAnotherAccount(than: "Sarah@SmileDental.ca"), "Addresses compare without case")
        #expect(signedIn.holdsAnotherAccount(than: "michael@smiledental.ca"))
        let newClinic = SessionStore(
            auth: auth, state: .needsClinic(Account(userID: UUID(), email: "owner@newclinic.ca", fullName: "Owner"))
        )
        #expect(newClinic.holdsAnotherAccount(than: "sarah@smiledental.ca"))
        #expect(!newClinic.holdsAnotherAccount(than: "owner@newclinic.ca"))
    }
}
