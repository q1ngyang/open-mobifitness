import XCTest
import UserNotifications
@testable import OpenMOBI

final class NotificationTests:XCTestCase {
    func testStatePrivacyAndStaleReturn() {
        let id = UUID()
        func notice(_ running:Bool, _ connected:Bool, _ completed:Bool, _ elapsed:Int?) -> TrainingNotice {
            TrainingNotice(session:id,running:running,connected:connected,completed:completed,elapsedMs:elapsed,demo:true)
        }
        XCTAssertEqual(notice(false,false,false,0).key,"notification_disconnected")
        XCTAssertEqual(notice(false,true,true,60000).key,"plan_finished")
        XCTAssertEqual(notice(false,true,false,nil).key,"control_only")
        XCTAssertEqual(notice(false,true,false,5000).detail,"00:00:05")
        XCTAssertEqual(notice(false,true,false,5000).key,"notification_paused")
        XCTAssertEqual(notice(true,true,false,5000),notice(true,true,false,6000))
        let content = notice(true,true,false,5000).content()
        XCTAssertEqual(content.title,loc("demoShort")+" · "+label("notification_active"))
        XCTAssertEqual(content.interruptionLevel,.passive)
        XCTAssertNil(content.sound)
        XCTAssertEqual(content.userInfo.count,1)
        XCTAssertEqual(TrainingNotice.current(content.userInfo,active:id),id)
        XCTAssertNil(TrainingNotice.current(content.userInfo,active:nil))
        XCTAssertNil(TrainingNotice.current(content.userInfo,active:UUID()))
        XCTAssertNil(TrainingNotice.current(["workout":"invalid"],active:id))
        let gap = TrainingNotice(session:id,running:true,connected:true,completed:false,elapsedMs:1000,
                                 demo:false,interrupted:true)
        XCTAssertEqual(gap.key,"setpointInterrupted")
        XCTAssertEqual(gap.content().userInfo.count,1)
        XCTAssertEqual(TrainingNotice.current(gap.content().userInfo,active:id),id)
        XCTAssertNil(gap.content().sound)
    }
}
