//
//  PlayerViewController.m
//  iOSAnixart
//
//  Created by Toilettrauma on 07.10.2024.
//

#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import "PlayerViewController.h"
#import "AppColor.h"
#import "LibanixartApi.h"
#import "StringCvt.h"

@interface PlayerViewController : AVPlayerViewController
@property(nonatomic) BOOL forced_landscape;
@property(nonatomic, retain) UIButton* rotate_button;
@property(nonatomic, retain) NSTimer* rotate_button_hide_timer;
@end

@interface PlayerController ()
@property(atomic) anixart::ReleaseID release_id;
@property(atomic) anixart::EpisodeSourceID source_id;
@property(atomic) long source_position;
@property(nonatomic, retain) LibanixartApi* api_proxy;
@property(nonatomic) std::unordered_map<std::string, std::string> streams_arr;
@property(nonatomic, retain) NSURL* selected_stream_url;
@property(nonatomic, weak) PlayerViewController* player_view_controller;
@property(nonatomic, retain) AVPictureInPictureController* pip_controller;
@property(nonatomic) BOOL just_restored_pip;
@property(nonatomic, retain) NSTimer* stall_watchdog;
@property(nonatomic) NSInteger stalled_ticks;
@property(nonatomic) NSInteger recovery_attempts;

@end

// Playback stall handling: Kodik HLS streams sometimes stop loading segments and AVPlayer
// waits forever. A manual pause/play fixes it, so the watchdog does the same automatically.
static const NSTimeInterval kWatchdogInterval = 1.0;
static const NSInteger kStallTicksBeforeNudge = 5;      // ~5 s stuck -> seek in place + play
static const NSInteger kNudgesBeforeReload = 2;         // still stuck -> recreate player item
static const NSTimeInterval kForwardBufferSeconds = 60;
static NSString* const kPlayerLogFileName = @"player.log";

static const std::string_view preferred_quality = "720";
std::string choose_quality(const std::unordered_map<std::string, std::string>& quals, const std::string_view preffered) {
    auto preferred = quals.find(std::string(preffered.data()));
    if (preferred != quals.end()) {
        return preferred->second;
    }		
    long long_quality = 0;
    std::string quality_url;
    for (auto& [q, u] : quals) {
        long this_long_quality = std::stol(q);
        if (long_quality < this_long_quality) {
            long_quality = this_long_quality;
            quality_url.assign(u);
        }
    }
    return quality_url;
}

@implementation PlayerViewController

static const NSTimeInterval kRotateButtonHideDelay = 3.0;
static const CGFloat kRotateButtonSize = 44;

-(void)viewDidLoad {
    [super viewDidLoad];
    [self setupRotateButton];
}

-(UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return _forced_landscape ? UIInterfaceOrientationMaskLandscape : UIInterfaceOrientationMaskAllButUpsideDown;
}

// Rotate button works even with the iPhone orientation lock enabled
-(void)setupRotateButton {
    _rotate_button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration* config = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
    [_rotate_button setImage:[UIImage systemImageNamed:@"rotate.right" withConfiguration:config] forState:UIControlStateNormal];
    _rotate_button.tintColor = [UIColor whiteColor];
    _rotate_button.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.45];
    _rotate_button.layer.cornerRadius = kRotateButtonSize / 2;
    [_rotate_button addTarget:self action:@selector(onRotatePressed) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_rotate_button];

    _rotate_button.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_rotate_button.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16],
        [_rotate_button.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
        [_rotate_button.widthAnchor constraintEqualToConstant:kRotateButtonSize],
        [_rotate_button.heightAnchor constraintEqualToConstant:kRotateButtonSize],
    ]];

    // Show the button again whenever the user taps the video (alongside the native controls)
    UITapGestureRecognizer* tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(showRotateButton)];
    tap.cancelsTouchesInView = NO;
    tap.delegate = (id<UIGestureRecognizerDelegate>)self;
    [self.view addGestureRecognizer:tap];
    [self showRotateButton];
}

-(BOOL)gestureRecognizer:(UIGestureRecognizer*)gesture_recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer*)other {
    return YES;
}

-(void)showRotateButton {
    [self.view bringSubviewToFront:_rotate_button];
    [UIView animateWithDuration:0.2 animations:^{
        self.rotate_button.alpha = 1;
    }];
    [_rotate_button_hide_timer invalidate];
    __weak PlayerViewController* weak_self = self;
    _rotate_button_hide_timer = [NSTimer scheduledTimerWithTimeInterval:kRotateButtonHideDelay repeats:NO block:^(NSTimer* timer) {
        [UIView animateWithDuration:0.3 animations:^{
            weak_self.rotate_button.alpha = 0;
        }];
    }];
}

-(void)onRotatePressed {
    UIInterfaceOrientation current = self.view.window.windowScene.interfaceOrientation;
    _forced_landscape = !UIInterfaceOrientationIsLandscape(current);
    [self showRotateButton];
    if (@available(iOS 16.0, *)) {
        [self setNeedsUpdateOfSupportedInterfaceOrientations];
        UIWindowScene* scene = self.view.window.windowScene;
        UIInterfaceOrientationMask target = _forced_landscape ? UIInterfaceOrientationMaskLandscapeRight : UIInterfaceOrientationMaskPortrait;
        UIWindowSceneGeometryPreferencesIOS* prefs = [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:target];
        [scene requestGeometryUpdateWithPreferences:prefs errorHandler:nil];
    }
}

-(void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_rotate_button_hide_timer invalidate];
    _forced_landscape = NO;
}

@end

@implementation PlayerController

-(instancetype)init {
    self = [super init];
    
    _release_id = static_cast<anixart::ReleaseID>(-1);
    _source_id = static_cast<anixart::EpisodeSourceID>(-1);
    _source_position = -1;
    _api_proxy = [LibanixartApi sharedInstance];
    [self setupLayout];
    
    return self;
}

-(void)loadStreamsAndAutoPlay:(BOOL)auto_play completion:(void(^)(BOOL errored))completion_handler {
    __block BOOL stream_founded = NO;
    [_api_proxy performAsyncBlock:^BOOL(anixart::Api* api){
        auto ep_target = self->_api_proxy.api->episodes().get_episode_target(self->_release_id, self->_source_id, static_cast<int32_t>(self->_source_position));
        self->_streams_arr = self->_api_proxy.parsers->extract_info(ep_target->url);
        auto selected_stream = choose_quality(self->_streams_arr, preferred_quality);
        self->_selected_stream_url = [NSURL URLWithString:TO_NSSTRING(selected_stream)];
        stream_founded = !self->_streams_arr.empty();
        return YES;
    } withUICompletion:^{
        completion_handler(!stream_founded);
        if (!stream_founded) {
            UIAlertController* alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"app.player.stream_not_found_error.title", "") message:NSLocalizedString(@"app.player.stream_not_found_error.message", "") preferredStyle:UIAlertControllerStyleAlert];
            UIAlertAction* default_action = [UIAlertAction actionWithTitle:NSLocalizedString(@"app.player.stream_not_found_error.default_action.text", "") style:UIAlertActionStyleDefault
               handler:^(UIAlertAction * action) {
                [self->_player_view_controller dismissViewControllerAnimated:YES completion:nil];
            }];
            [alert addAction:default_action];
            [self showViewController:alert];
            return;
        }
        if (auto_play) {
            [self runPlayer];
        }
    }];
}

-(void)playWithReleaseID:(anixart::ReleaseID)release_id sourceID:(anixart::EpisodeSourceID)source_id position:(long)position autoShow:(BOOL)auto_show completion:(void(^)(BOOL errored))completion_handler {
    _release_id = release_id;
    _source_id = source_id;
    _source_position = position;
    
//    _pip_controller = [AVPictureInPictureController alloc] init;
    
    if (_player_view_controller) {
        _player_view_controller.player = nil;
    }
    
    PlayerViewController* player_view_controller = [PlayerViewController new];
    [player_view_controller setDelegate:self];
    player_view_controller.modalPresentationStyle = UIModalPresentationFullScreen;
//    [_pip_controller stopPictureInPicture];
    
    _player_view_controller = player_view_controller;
    
    [_pip_controller setDelegate:self];
    [self loadStreamsAndAutoPlay:YES completion:completion_handler];
    if (auto_show) {
        [self showViewController:player_view_controller];
    }
}

-(void)showAndRunPlayer {
    [self showViewController:_player_view_controller];
    [self runPlayer];
}

-(void)showViewController:(UIViewController*)view_controller {
    UIViewController* top_view_controller = [[[[UIApplication sharedApplication] delegate] window] rootViewController]; // should be MainTabBarController
    [top_view_controller presentViewController:view_controller animated:NO completion:nil];
}

-(void)playWithURL:(NSURL*)url {
    _selected_stream_url = url;
    [self runPlayer];
}

-(AVPlayerItem*)makePlayerItem {
    AVPlayerItem* item = [AVPlayerItem playerItemWithURL:_selected_stream_url];
    item.preferredForwardBufferDuration = kForwardBufferSeconds;
    return item;
}

-(void)runPlayer {
    [self stopObservingPlayback];
    AVPlayer* player = [AVPlayer playerWithPlayerItem:[self makePlayerItem]];
    player.automaticallyWaitsToMinimizeStalling = YES;
    _player_view_controller.player = player;
    [player play];
    [self startObservingPlayback];
    [self logEvent:[NSString stringWithFormat:@"start %@", _selected_stream_url.absoluteString]];
    
    _player_view_controller.view.backgroundColor = [UIColor blackColor];
    
    AVMutableMetadataItem* title = [AVMutableMetadataItem new];
    title.identifier = AVMetadataCommonIdentifierTitle;
    title.value = @"YO";
    title.extendedLanguageTag = @"und";
    AVMutableMetadataItem* desc = [AVMutableMetadataItem new];
    desc.identifier = AVMetadataCommonIdentifierArtist;
    desc.value = @"HO";
    desc.extendedLanguageTag = @"und";
    _player_view_controller.player.currentItem.externalMetadata = @[
        title,
        desc
    ];
}

-(void)setupLayout {
//    _player_view_controller.view.backgroundColor = [AppColorProvider backgroundColor];
}

#pragma mark - Stall recovery

-(void)startObservingPlayback {
    _stalled_ticks = 0;
    _recovery_attempts = 0;
    NSNotificationCenter* center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(onPlaybackStalled:) name:AVPlayerItemPlaybackStalledNotification object:nil];
    [center addObserver:self selector:@selector(onErrorLogEntry:) name:AVPlayerItemNewErrorLogEntryNotification object:nil];
    [center addObserver:self selector:@selector(onFailedToPlayToEnd:) name:AVPlayerItemFailedToPlayToEndTimeNotification object:nil];

    __weak PlayerController* weak_self = self;
    _stall_watchdog = [NSTimer scheduledTimerWithTimeInterval:kWatchdogInterval repeats:YES block:^(NSTimer* timer) {
        [weak_self watchdogTick];
    }];
}

-(void)stopObservingPlayback {
    [_stall_watchdog invalidate];
    _stall_watchdog = nil;
    NSNotificationCenter* center = [NSNotificationCenter defaultCenter];
    [center removeObserver:self name:AVPlayerItemPlaybackStalledNotification object:nil];
    [center removeObserver:self name:AVPlayerItemNewErrorLogEntryNotification object:nil];
    [center removeObserver:self name:AVPlayerItemFailedToPlayToEndTimeNotification object:nil];
}

-(void)watchdogTick {
    AVPlayer* player = _player_view_controller.player;
    if (!player) {
        [self stopObservingPlayback];
        return;
    }
    if (player.timeControlStatus != AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate) {
        // Playing, or paused by the user: nothing to recover
        if (player.timeControlStatus == AVPlayerTimeControlStatusPlaying) {
            _recovery_attempts = 0;
        }
        _stalled_ticks = 0;
        return;
    }
    _stalled_ticks += 1;
    if (_stalled_ticks < kStallTicksBeforeNudge) {
        return;
    }
    _stalled_ticks = 0;
    _recovery_attempts += 1;
    if (_recovery_attempts <= kNudgesBeforeReload) {
        [self nudgePlayer:player];
    } else {
        [self reloadPlayerItem:player];
    }
}

// Same as the user's manual pause/play: re-request the current segment
-(void)nudgePlayer:(AVPlayer*)player {
    CMTime now = player.currentTime;
    [self logEvent:[NSString stringWithFormat:@"stall: nudge #%ld at %.1fs, reason=%@", (long)_recovery_attempts, CMTimeGetSeconds(now), player.reasonForWaitingToPlay ?: @"-"]];
    [player pause];
    [player seekToTime:now toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
        [player play];
    }];
}

// Recreate the item (fresh connections) and continue from the same position
-(void)reloadPlayerItem:(AVPlayer*)player {
    CMTime now = player.currentTime;
    [self logEvent:[NSString stringWithFormat:@"stall: reload item at %.1fs", CMTimeGetSeconds(now)]];
    _recovery_attempts = 0;
    [player replaceCurrentItemWithPlayerItem:[self makePlayerItem]];
    [player seekToTime:now toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
        [player play];
    }];
}

-(void)onPlaybackStalled:(NSNotification*)notification {
    if (notification.object != _player_view_controller.player.currentItem) return;
    AVPlayerItemAccessLogEvent* access = _player_view_controller.player.currentItem.accessLog.events.lastObject;
    [self logEvent:[NSString stringWithFormat:@"stalled notification, observedBitrate=%.0f indicatedBitrate=%.0f", access.observedBitrate, access.indicatedBitrate]];
}

-(void)onErrorLogEntry:(NSNotification*)notification {
    AVPlayerItem* item = notification.object;
    if (item != _player_view_controller.player.currentItem) return;
    AVPlayerItemErrorLogEvent* event = item.errorLog.events.lastObject;
    [self logEvent:[NSString stringWithFormat:@"error status=%ld domain=%@ comment=%@ uri=%@", (long)event.errorStatusCode, event.errorDomain, event.errorComment, event.URI]];
}

-(void)onFailedToPlayToEnd:(NSNotification*)notification {
    if (notification.object != _player_view_controller.player.currentItem) return;
    NSError* error = notification.userInfo[AVPlayerItemFailedToPlayToEndTimeErrorKey];
    [self logEvent:[NSString stringWithFormat:@"failed to play to end: %@", error.localizedDescription]];
}

// Appends to Documents/player.log (visible in the Files app) so playback problems can be diagnosed
-(void)logEvent:(NSString*)message {
    NSURL* docs = [[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    if (!docs) return;
    NSURL* log_url = [docs URLByAppendingPathComponent:kPlayerLogFileName];
    NSString* line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], message];
    NSData* data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle* handle = [NSFileHandle fileHandleForWritingToURL:log_url error:nil];
    if (!handle) {
        [data writeToURL:log_url atomically:YES];
        return;
    }
    [handle seekToEndOfFile];
    [handle writeData:data];
    [handle closeFile];
}

-(AVPlayerViewController*)getPlayer {
    return _player_view_controller;
}

+(instancetype)sharedInstance {
    static PlayerController* sharedInstance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        sharedInstance = [PlayerController new];
    });
    return sharedInstance;
}

-(void)playerViewControllerWillStartPictureInPicture:(AVPlayerViewController*)player_view_controller{

}
-(void)playerViewControllerDidStopPictureInPicture:(AVPlayerViewController*)player_view_controller {
    if (!_just_restored_pip) {
        [self stopObservingPlayback];
        _player_view_controller.player = nil;
    }
    _just_restored_pip = false;
}

-(void)playerViewController:(AVPlayerViewController *)player_view_controller restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL restored))completion_handler {
    /* cancelled by PlayerController */
    _just_restored_pip = true;
    if (!player_view_controller.player) {
        completion_handler(YES);
        return;
    }
    [self showViewController:player_view_controller];
//    completion_handler(YES);
}

@end
