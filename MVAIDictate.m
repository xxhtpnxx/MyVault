#import "MVAIDictate.h"
#import "MVAIChat.h"
#import "MVToast.h"
#import <AVFoundation/AVFoundation.h>
#import <Speech/Speech.h>

extern void MVKBAITranscribe(NSString *wavPath, void (^done)(NSString *text, NSString *err, BOOL noGemini));

@interface MVAIDictate () <AVAudioRecorderDelegate>
@end

@implementation MVAIDictate {
    void (^_use)(NSString *);
    AVAudioRecorder *_rec;
    NSString *_path;
    UIButton *_mic;
    UILabel *_status, *_time;
    NSTimer *_tick;
    BOOL _busy;
}

+ (UIViewController *)_top {
    UIWindow *win = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) { win = w; break; }
        if (win) break;
    }
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}

+ (void)presentUse:(void (^)(NSString *))use {
    if (![NSBundle.mainBundle objectForInfoDictionaryKey:@"NSMicrophoneUsageDescription"]) {
        [MVToast showMessage:@"🎙 App này không cho dùng micro. Thử trong Zalo, Messenger hoặc Facebook"];
        return;
    }
    MVAIDictate *d = [MVAIDictate new];
    d->_use = [use copy];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:d];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        nav.sheetPresentationController.detents = @[ UISheetPresentationControllerDetent.mediumDetent ];
        nav.sheetPresentationController.prefersGrabberVisible = YES;
    }
    UIViewController *top = [self _top];
    if (!top) return;
    [top presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = @"🎙 Nói ra tin";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(_close)];
    UILabel *hint = [UILabel new];
    hint.text = @"Chạm nút đỏ rồi nói tự nhiên, vd: \"nhà 4 tầng Văn Phú, ngõ ô tô, 3 ngủ 3 vệ sinh, có điều hoà, 8 triệu, vào ở ngay\". Nói xong chạm lại để AI viết.";
    hint.numberOfLines = 0;
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.textAlignment = NSTextAlignmentCenter;
    _mic = [UIButton buttonWithType:UIButtonTypeCustom];
    [_mic setTitle:@"🎙" forState:UIControlStateNormal];
    _mic.titleLabel.font = [UIFont systemFontOfSize:40];
    _mic.backgroundColor = [UIColor.systemRedColor colorWithAlphaComponent:0.15];
    _mic.layer.cornerRadius = 48;
    _mic.layer.borderWidth = 2;
    _mic.layer.borderColor = UIColor.systemRedColor.CGColor;
    [_mic addTarget:self action:@selector(_tap) forControlEvents:UIControlEventTouchUpInside];
    _time = [UILabel new];
    _time.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightMedium];
    _time.textAlignment = NSTextAlignmentCenter;
    _status = [UILabel new];
    _status.text = @"Chạm để bắt đầu nói";
    _status.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    _status.textAlignment = NSTextAlignmentCenter;
    _status.numberOfLines = 0;
    for (UIView *v in @[ hint, _mic, _time, _status ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [hint.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [hint.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],
        [hint.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],
        [_mic.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:22],
        [_mic.centerXAnchor constraintEqualToAnchor:g.centerXAnchor],
        [_mic.widthAnchor constraintEqualToConstant:96],
        [_mic.heightAnchor constraintEqualToConstant:96],
        [_time.topAnchor constraintEqualToAnchor:_mic.bottomAnchor constant:12],
        [_time.centerXAnchor constraintEqualToAnchor:g.centerXAnchor],
        [_status.topAnchor constraintEqualToAnchor:_time.bottomAnchor constant:6],
        [_status.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],
        [_status.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],
    ]];
}

- (void)_close { [self _stopRecording]; [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)_tap {
    if (_busy) return;
    if (_rec.isRecording) { [self _finish]; return; }
    __weak typeof(self) ws = self;
    [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) me = ws; if (!me) return;
            if (!granted) { me->_status.text = @"❌ Chưa cho phép micro. Vào Cài đặt iPhone → app này → bật Micrô"; return; }
            [me _start];
        });
    }];
}

- (void)_start {
    AVAudioSession *s = AVAudioSession.sharedInstance;
    NSError *e = nil;
    [s setCategory:AVAudioSessionCategoryPlayAndRecord mode:AVAudioSessionModeDefault
           options:AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetooth error:&e];
    [s setActive:YES error:&e];
    _path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"mv-noi-ra-tin.wav"];
    [NSFileManager.defaultManager removeItemAtPath:_path error:nil];
    NSDictionary *fmt = @{ AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @16000, AVNumberOfChannelsKey: @1,
                           AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO };
    _rec = [[AVAudioRecorder alloc] initWithURL:[NSURL fileURLWithPath:_path] settings:fmt error:&e];
    _rec.delegate = self;
    if (!_rec || ![_rec recordForDuration:90]) { _status.text = [@"❌ Không ghi âm được: " stringByAppendingString:e.localizedDescription ?: @"?"]; return; }
    _mic.backgroundColor = UIColor.systemRedColor;
    [_mic setTitle:@"⏹" forState:UIControlStateNormal];
    _status.text = @"Đang nghe… chạm lại khi nói xong";
    __weak typeof(self) ws = self;
    _tick = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) {
        typeof(self) me = ws; if (!me) { [t invalidate]; return; }
        NSInteger sec = (NSInteger)me->_rec.currentTime;
        me->_time.text = [NSString stringWithFormat:@"%ld:%02ld / 1:30", (long)(sec / 60), (long)(sec % 60)];
    }];
}

- (void)_stopRecording {
    [_tick invalidate]; _tick = nil;
    if (_rec.isRecording) [_rec stop];
    [AVAudioSession.sharedInstance setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:nil];
}

- (void)audioRecorderDidFinishRecording:(AVAudioRecorder *)r successfully:(BOOL)ok {
    if (!_busy && ok && r == _rec) [self _finish];   // hết 1:30 thì tự dừng
}

- (void)_finish {
    if (_busy) return;
    _busy = YES;
    NSTimeInterval dur = _rec.currentTime;
    [self _stopRecording];
    _mic.backgroundColor = [UIColor.systemGrayColor colorWithAlphaComponent:0.2];
    [_mic setTitle:@"⏳" forState:UIControlStateNormal];
    if (dur > 0 && dur < 1.2) { _busy = NO; [_mic setTitle:@"🎙" forState:UIControlStateNormal]; _status.text = @"Ngắn quá, chạm và nói lại nhé"; return; }
    _status.text = @"Đang chép lời bạn nói…";
    __weak typeof(self) ws = self;
    NSString *path = _path;
    MVKBAITranscribe(path, ^(NSString *text, NSString *err, BOOL noGemini) {
        typeof(self) me = ws; if (!me) return;
        if (text.length) { [me _gotText:text]; return; }
        if (noGemini) { [me _appleSpeech:path]; return; }
        [me _fail:err];
    });
}

// Không có khoá Gemini: dùng nhận giọng nói của iPhone (cần app cho phép)
- (void)_appleSpeech:(NSString *)path {
    if (![NSBundle.mainBundle objectForInfoDictionaryKey:@"NSSpeechRecognitionUsageDescription"]) {
        [self _fail:@"App này không cho dùng nhận giọng nói của iPhone. Dán khoá Gemini (miễn phí) ở Cài đặt → CopyHTPN → Facebook để chép lời ở mọi app"];
        return;
    }
    __weak typeof(self) ws = self;
    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) me = ws; if (!me) return;
            if (st != SFSpeechRecognizerAuthorizationStatusAuthorized) { [me _fail:@"Chưa cho phép nhận giọng nói"]; return; }
            SFSpeechRecognizer *r = [[SFSpeechRecognizer alloc] initWithLocale:[NSLocale localeWithLocaleIdentifier:@"vi-VN"]];
            if (!r.isAvailable) { [me _fail:@"Nhận giọng nói tiếng Việt chưa sẵn sàng (cần mạng)"]; return; }
            SFSpeechURLRecognitionRequest *rq = [[SFSpeechURLRecognitionRequest alloc] initWithURL:[NSURL fileURLWithPath:path]];
            rq.shouldReportPartialResults = NO;
            [r recognitionTaskWithRequest:rq resultHandler:^(SFSpeechRecognitionResult *res, NSError *e) {
                if (!res.isFinal && !e) return;
                NSString *t = res.bestTranscription.formattedString;
                dispatch_async(dispatch_get_main_queue(), ^{
                    typeof(self) m2 = ws; if (!m2) return;
                    if (t.length) [m2 _gotText:t]; else [m2 _fail:e.localizedDescription ?: @"Không nghe rõ"];
                });
            }];
        });
    }];
}

- (void)_fail:(NSString *)err {
    _busy = NO;
    [_mic setTitle:@"🎙" forState:UIControlStateNormal];
    _mic.backgroundColor = [UIColor.systemRedColor colorWithAlphaComponent:0.15];
    _status.text = [@"❌ " stringByAppendingString:err ?: @"Không chép được lời"];
}

- (void)_gotText:(NSString *)text {
    void (^use)(NSString *) = _use;
    UIViewController *host = self.navigationController.presentingViewController;
    [self dismissViewControllerAnimated:YES completion:^{
        (void)host;
        [MVAIChat presentWithSource:text
                            autoCmd:@"Đây là ghi chú giọng nói của mình về 1 căn cho thuê (có thể nói lộn xộn, số viết bằng chữ). Viết thành bài đăng cho thuê hoàn chỉnh, đổi số đọc bằng chữ thành chữ số (tám triệu → 8 triệu), chỉ dùng thông tin có trong lời nói."
                                use:use];
    }];
}
@end
