package enum Intent: Equatable {
    case move(Double, Double), scroll(Double, Double)
    case down(String), up(String), tap(String)
    case action(String), hud(String), stop
}

package struct FusionContext {
    package var browser, visible: Bool
    package var generation: Int
    package var voice, memo, busy, prompt, review, wheelClick, wheelEnabled: Bool
    package var wheelFolders: Set<Int>
    package init(browser: Bool = false, visible: Bool = false, generation: Int = 0,
                 voice: Bool = false, memo: Bool = false, busy: Bool = false, prompt: Bool = false,
                 review: Bool = false, wheelFolders: Set<Int> = [], wheelClick: Bool = false,
                 wheelEnabled: Bool = true) {
        self.browser = browser; self.visible = visible; self.generation = generation
        self.voice = voice; self.memo = memo; self.busy = busy; self.prompt = prompt
        self.review = review; self.wheelFolders = wheelFolders
        self.wheelClick = wheelClick; self.wheelEnabled = wheelEnabled
    }
}
