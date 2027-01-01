import XCTest
@testable import SingWave

final class PtloginProtocolTests: XCTestCase {
    func testHash33MatchesReferenceVectors() {
        XCTAssertEqual(PtloginQRService.hash33("abc", initial: 5381), 193485963)
        let qrsig = "d0474403af3450c972c1faf5192e234aa4ff185d38800119132537a9fe89ce3b525e5c3e6455e687e372fcb009875aa1dfbbf8629cdd07367cecb6c0fd37cadf"
        XCTAssertEqual(PtloginQRService.hash33(qrsig, initial: 0), 960887742)
        XCTAssertEqual(PtloginQRService.hash33("P_uExample_sKey123!@#", initial: 5381), 646876522)
    }

    func testParsePtuiCBResponses() {
        let waiting = PtloginQRService.parsePtuiArguments("ptuiCB('66','0','','0','二维码未失效。', '')")
        XCTAssertEqual(waiting?.count, 6)
        XCTAssertEqual(waiting?.first, "66")

        let scanned = PtloginQRService.parsePtuiArguments("ptuiCB('67','0','','0','二维码已扫描。', '')\n")
        XCTAssertEqual(scanned?.first, "67")

        let ok = PtloginQRService.parsePtuiArguments("ptuiCB('0','0','https://ssl.ptlogin2.graph.qq.com/check_sig?ptcode=123','0','登录成功','')")
        XCTAssertEqual(ok?.first, "0")
        XCTAssertEqual(ok?[2], "https://ssl.ptlogin2.graph.qq.com/check_sig?ptcode=123")

        XCTAssertNil(PtloginQRService.parsePtuiArguments("<html>bad gateway</html>"))
        XCTAssertNil(PtloginQRService.parsePtuiArguments("alert('x')"))
    }

    func testCookieValueExtractionWithDomainAndCommaSplit() {
        let qrsigHeader = "qrsig=d04744abc;Path=/;Domain=ptlogin2.qq.com;Secure;"
        XCTAssertEqual(PtloginQRService.cookieValue(setCookieHeader: qrsigHeader, name: "qrsig", domain: "ptlogin2.qq.com"), "d04744abc")
        XCTAssertNil(PtloginQRService.cookieValue(setCookieHeader: qrsigHeader, name: "qrsig", domain: "qq.com"))

        let joined = "p_uin=o0123456789; Path=/; Domain=graph.qq.com; Expires=Thu, 01-Jan-2099 00:00:00 GMT; Secure, p_skey=AbCdEfGhIjKl; Path=/; Domain=graph.qq.com; Secure, pt_oauth_token=XYZ123; Path=/; Domain=graph.qq.com"
        XCTAssertEqual(PtloginQRService.cookieValue(setCookieHeader: joined, name: "p_uin", domain: "graph.qq.com"), "o0123456789")
        XCTAssertEqual(PtloginQRService.cookieValue(setCookieHeader: joined, name: "p_skey", domain: "graph.qq.com"), "AbCdEfGhIjKl")
        XCTAssertEqual(PtloginQRService.cookieValue(setCookieHeader: joined, name: "pt_oauth_token", domain: "graph.qq.com"), "XYZ123")
        XCTAssertNil(PtloginQRService.cookieValue(setCookieHeader: joined, name: "p_skey", domain: "qq.com"))
    }

    func testFormEncoding() {
        XCTAssertEqual(PtloginQRService.formEncodeComponent("https://y.qq.com/"), "https%3A%2F%2Fy.qq.com%2F")
        let encoded = PtloginQRService.formEncoded([("login_type", "1"), ("surl", "https://y.qq.com/")])
        XCTAssertEqual(encoded, "login_type=1&surl=https%3A%2F%2Fy.qq.com%2F")
    }

    func testDirectCredentialCookieHeader() {
        let cred = DirectQMCredential(uin: "12345678", musicid: "12345678", musickey: "Q_H_MUSICKEY")
        XCTAssertEqual(cred.cookieHeader, "uin=12345678; qqmusic_uin=12345678; qm_keyst=Q_H_MUSICKEY; qqmusic_key=Q_H_MUSICKEY")
    }
}
