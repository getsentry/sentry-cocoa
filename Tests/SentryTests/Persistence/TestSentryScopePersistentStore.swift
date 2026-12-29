@_spi(Private) @testable import Sentry
import SentryTestUtils

class TestSentryScopePersistentStore: SentryScopePersistentStore {
    let moveAllCurrentStateToPreviousStateInvocations = Invocations<Void>()
    let writeContextToDiskInvocations = Invocations<Contexts>()
    let writeUserToDiskInvocations = Invocations<User>()

    override func moveAllCurrentStateToPreviousState() {
        moveAllCurrentStateToPreviousStateInvocations.record(())
        super.moveAllCurrentStateToPreviousState()
    }
    
    override func writeContextToDisk(contexts: Contexts) {
        writeContextToDiskInvocations.record(contexts)
        super.writeContextToDisk(contexts: contexts)
    }
    
    override func writeUserToDisk(user: User) {
        writeUserToDiskInvocations.record(user)
        super.writeUserToDisk(user: user)
    }
}
