import AVFoundation
import Darwin
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        CrashGuard.install()
        prewarmDNSAsync()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
        } catch {
        }
        return true
    }

    private func prewarmDNSAsync() {
        let hosts = [
            "cinejoy.pk",
            "api.themoviedb.org",
            "image.tmdb.org",
            "lists2.wing.st",
            "server2.wing.st",
            "fonts.gstatic.com",
            "api2.wing.st",
            "imdb2.wing.st",
            "subs2.wing.st",
            "recaps.wing.st",
            "trailers.wing.st",
            "api.introdb.app",
            "api.theintrodb.org",
            "erebus.cursed.st",
            "nebula.bright67.online"
        ]
        let queue = DispatchQueue(label: "pk.cinejoy.ios.dnswarm", qos: .utility, attributes: .concurrent)
        let limit = DispatchSemaphore(value: 4)
        for host in hosts {
            queue.async {
                limit.wait()
                defer { limit.signal() }
                var hints = addrinfo()
                hints.ai_family = AF_UNSPEC
                hints.ai_socktype = SOCK_STREAM
                var res: UnsafeMutablePointer<addrinfo>?
                if getaddrinfo(host, "443", &hints, &res) == 0, let info = res {
                    freeaddrinfo(info)
                }
            }
        }
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
}
