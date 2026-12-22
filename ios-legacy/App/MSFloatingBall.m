#import "MSFloatingBall.h"
#import "MSPlayerEngine.h"
#import "MSUtilities.h"
#import "MSUI.h"
#import <QuartzCore/QuartzCore.h>

@class MSFloatingBallController;

@interface MSFloatingBallView : UIView {
    UIImage *_cover;
    BOOL _compact;
}
@property (nonatomic, weak) MSFloatingBallController *controller;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UILabel *lyricLabel;
@property (nonatomic, strong) UIButton *prevButton;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIButton *nextButton;
@property (nonatomic, strong) UIButton *shrinkButton;
- (void)setCover:(UIImage *)cover;
- (void)setCompact:(BOOL)compact;
@end

@interface MSFloatingBallController () <MSPlayerEngineListener, UIGestureRecognizerDelegate>
@end

@implementation MSFloatingBallController {
    MSFloatingBallView *_ball;
    UIView *_host;
    BOOL _shown;
    BOOL _compact;
    BOOL _animating;
    BOOL _peeking;
    NSTimer *_peekTimer;
    CGPoint _panStartOrigin;
    CGFloat _density;
}

+ (instancetype)shared {
    static MSFloatingBallController *obj = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obj = [[MSFloatingBallController alloc] init]; });
    return obj;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _density = 1.0;
        if ([[UIScreen mainScreen] respondsToSelector:@selector(scale)]) _density = [[UIScreen mainScreen] scale];
        [[MSPlayerEngine shared] addListener:self];
    }
    return self;
}

- (CGFloat)compactSize { return 64.0; }
- (CGFloat)expandedW { return 300.0; }
- (CGFloat)expandedH { return 108.0; }
- (CGRect)screenBounds { return [[UIScreen mainScreen] bounds]; }

- (BOOL)isShown { return _shown; }
- (BOOL)isCompact { return _compact; }

- (UIView *)hostWindow {
    UIWindow *win = [[UIApplication sharedApplication] keyWindow];
    if (!win) {
        NSArray *wins = [[UIApplication sharedApplication] windows];
        if ([wins count] > 0) win = wins[0];
    }
    return win;
}

- (MSFloatingBallView *)buildBall {
    MSFloatingBallView *v = [[MSFloatingBallView alloc] initWithFrame:CGRectMake(0, 0, [self compactSize], [self compactSize])];
    v.backgroundColor = [UIColor clearColor];
    v.controller = self;
    v.opaque = NO;

    UIFont *f = [UIFont systemFontOfSize:14];
    v.titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    v.titleLabel.font = f;
    v.titleLabel.textColor = [UIColor colorWithWhite:0.13 alpha:1];
    v.titleLabel.backgroundColor = [UIColor clearColor];
    v.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    v.artistLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    v.artistLabel.font = [UIFont systemFontOfSize:11];
    v.artistLabel.textColor = [UIColor colorWithWhite:0.47 alpha:1];
    v.artistLabel.backgroundColor = [UIColor clearColor];
    v.artistLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    v.lyricLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    v.lyricLabel.font = [UIFont systemFontOfSize:12];
    v.lyricLabel.textColor = [UIColor colorWithRed:0.23 green:0.43 blue:0.65 alpha:1];
    v.lyricLabel.backgroundColor = [UIColor clearColor];
    v.lyricLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    v.prevButton = [self panelButton:@"上一首" action:@selector(onPrev)];
    v.playButton = [self panelButton:@"播放" action:@selector(onPlay)];
    v.nextButton = [self panelButton:@"下一首" action:@selector(onNext)];
    v.shrinkButton = [UIButton buttonWithType:UIButtonTypeCustom];
    v.shrinkButton.frame = CGRectZero;
    [v.shrinkButton setTitle:@"−" forState:UIControlStateNormal];
    [v.shrinkButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    v.shrinkButton.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    v.shrinkButton.backgroundColor = [UIColor colorWithWhite:0.13 alpha:0.4];
    v.shrinkButton.layer.cornerRadius = 13;
    [v.shrinkButton addTarget:self action:@selector(onShrink) forControlEvents:UIControlEventTouchUpInside];

    [v addSubview:v.titleLabel];
    [v addSubview:v.artistLabel];
    [v addSubview:v.lyricLabel];
    [v addSubview:v.prevButton];
    [v addSubview:v.playButton];
    [v addSubview:v.nextButton];
    [v addSubview:v.shrinkButton];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
    pan.delegate = self;
    [v addGestureRecognizer:pan];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onTap:)];
    tap.delegate = self;
    [v addGestureRecognizer:tap];
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(onLongPress:)];
    lp.minimumPressDuration = 0.5;
    lp.delegate = self;
    [v addGestureRecognizer:lp];
    return v;
}

- (UIButton *)panelButton:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.titleLabel.font = [UIFont systemFontOfSize:11];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor darkGrayColor] forState:UIControlStateNormal];
    b.layer.borderColor = [UIColor colorWithWhite:0.82 alpha:1].CGColor;
    b.layer.borderWidth = 1;
    b.layer.cornerRadius = 6;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)show {
    if (_shown) {
        [_host bringSubviewToFront:_ball];
        [self refresh];
        return;
    }
    _host = [self hostWindow];
    if (!_host) return;
    if (!_ball) _ball = [self buildBall];
    _compact = [MSSettings shared].floatCompact;
    [_ball setCompact:_compact];
    _ball.frame = [self frameForCompact:_compact];
    [_host addSubview:_ball];
    [_host bringSubviewToFront:_ball];
    _shown = YES;
    [self refresh];
}

- (void)hide {
    if (!_shown) return;
    [_peekTimer invalidate]; _peekTimer = nil;
    _peeking = NO;
    [_ball removeFromSuperview];
    _shown = NO;
}

- (CGRect)frameForCompact:(BOOL)compact {
    MSSettings *st = [MSSettings shared];
    CGRect sb = [self screenBounds];
    CGFloat w = compact ? [self compactSize] : [self expandedW];
    CGFloat h = compact ? [self compactSize] : [self expandedH];
    CGFloat x, y;
    if (st.hasFloatPos) {
        x = (CGFloat)st.floatX; y = (CGFloat)st.floatY;
    } else {
        x = sb.size.width - w; y = sb.size.height / 3.0;
    }
    return [self clampFrame:CGRectMake(x, y, w, h)];
}

- (CGRect)clampFrame:(CGRect)r {
    CGRect sb = [self screenBounds];
    if (r.origin.x < 0) r.origin.x = 0;
    if (r.origin.y < 0) r.origin.y = 0;
    if (r.origin.x + r.size.width > sb.size.width) r.origin.x = MAX(0, sb.size.width - r.size.width);
    if (r.origin.y + r.size.height > sb.size.height) r.origin.y = MAX(0, sb.size.height - r.size.height);
    return r;
}

- (void)savePosition {
    MSSettings *st = [MSSettings shared];
    st.hasFloatPos = YES;
    st.floatX = _ball.frame.origin.x;
    st.floatY = _ball.frame.origin.y;
    st.floatCompact = _compact;
}

- (void)refresh {
    if (!_shown || !_ball) return;
    MSPlayerEngine *p = [MSPlayerEngine shared];
    [_ball setCover:p.artwork];
    _ball.titleLabel.text = [p currentTitle];
    _ball.artistLabel.text = [p currentArtist];
    NSString *lyric = [p currentLyricText];
    _ball.lyricLabel.text = [lyric length] > 0 ? lyric : @"";
    [_ball.playButton setTitle:(p.isPlaying ? @"暂停" : @"播放") forState:UIControlStateNormal];
    [_ball setNeedsDisplay];
    [_ball setNeedsLayout];
}

- (void)animateToCompact:(BOOL)toCompact target:(CGRect)target persist:(BOOL)persist {
    if (!_shown || !_ball) return;
    if (_animating) return;
    _animating = YES;
    [_peekTimer invalidate]; _peekTimer = nil;
    _compact = toCompact;
    [_ball setCompact:toCompact];
    [UIView animateWithDuration:0.24 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self->_ball.frame = target;
    } completion:^(BOOL finished) {
        self->_animating = NO;
        [self->_ball setCompact:toCompact];
        [self->_ball setNeedsDisplay];
        [self->_ball setNeedsLayout];
        if (persist) {
            self->_compact = toCompact;
            [self savePosition];
        }
        [self refresh];
    }];
}

- (void)collapseToEdge {
    if (!_shown || !_ball) return;
    if (_animating) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.26 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self collapseToEdge];
        });
        return;
    }
    CGRect sb = [self screenBounds];
    CGFloat cs = [self compactSize];
    CGFloat cx = (_ball.frame.origin.x + _ball.frame.size.width / 2.0) < sb.size.width / 2.0 ? 0 : sb.size.width - cs;
    CGFloat cy = MAX(0, MIN(_ball.frame.origin.y, sb.size.height - cs));
    [self animateToCompact:YES target:CGRectMake(cx, cy, cs, cs) persist:YES];
}

- (void)expandTemporarily {
    if (!_shown || _animating) return;
    CGRect sb = [self screenBounds];
    CGFloat ew = [self expandedW], eh = [self expandedH];
    CGFloat tx = _ball.frame.origin.x;
    if (tx + ew > sb.size.width) tx = sb.size.width - ew;
    if (tx < 0) tx = 0;
    CGFloat ty = _ball.frame.origin.y;
    if (ty + eh > sb.size.height) ty = sb.size.height - eh - 4;
    if (ty < 0) ty = 0;
    _peeking = YES;
    [self animateToCompact:NO target:CGRectMake(tx, ty, ew, eh) persist:NO];
    __weak MSFloatingBallController *weakSelf = self;
    _peekTimer = [NSTimer scheduledTimerWithTimeInterval:4.5 target:self selector:@selector(onPeekTimeout:) userInfo:nil repeats:NO];
    if (!_peekTimer) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf onPeekTimeout:nil];
        });
    }
}
- (void)onPeekTimeout:(NSTimer *)t {
    _peekTimer = nil;
    if (!_shown || _animating || !_peeking) return;
    _peeking = NO;
    if (_compact) return;
    // 仍贴边才自动缩回成圆球；已被拖离边缘则保持展开并记住位置
    CGRect sb = [self screenBounds];
    CGRect f = _ball.frame;
    BOOL nearEdge = (f.origin.x <= 28.0) || (sb.size.width - (f.origin.x + f.size.width) <= 28.0) ||
                    (f.origin.y <= 28.0) || (sb.size.height - (f.origin.y + f.size.height) <= 28.0);
    if (nearEdge) {
        [self collapseToEdge];
    } else {
        [self savePosition];
    }
}

- (void)unlock {
    if (!_shown) [self show];
    if (!_shown) return;
    [_peekTimer invalidate]; _peekTimer = nil;
    _peeking = NO;
    if (_animating) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.26 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self unlock];
        });
        return;
    }
    if (_compact) {
        CGRect sb = [self screenBounds];
        CGFloat ew = [self expandedW], eh = [self expandedH];
        CGFloat tx = _ball.frame.origin.x;
        if (tx + ew > sb.size.width) tx = sb.size.width - ew;
        if (tx < 0) tx = 0;
        CGFloat ty = _ball.frame.origin.y;
        if (ty + eh > sb.size.height) ty = sb.size.height - eh;
        if (ty < 0) ty = 0;
        [self animateToCompact:NO target:CGRectMake(tx, ty, ew, eh) persist:YES];
    } else {
        [self refresh];
    }
}

- (void)collapse {
    if (!_shown) return;
    if (_compact) return;
    [self collapseToEdge];
}

// ---------------------------------------------------------------- actions

- (void)onPrev { [[MSPlayerEngine shared] playPrev]; }
- (void)onPlay { [[MSPlayerEngine shared] togglePlayPause]; }
- (void)onNext { [[MSPlayerEngine shared] playNextManual]; }
- (void)onShrink {
    if (_shown && !_compact && !_animating) [self collapseToEdge];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    UIView *v = touch.view;
    if ([v isKindOfClass:[UIButton class]]) return NO;
    return YES;
}

- (void)onTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (_compact) [self expandTemporarily];
}

- (void)onPan:(UIPanGestureRecognizer *)g {
    if (!_shown || !_ball) return;
    if (g.state == UIGestureRecognizerStateBegan) {
        _animating = NO;
        _peeking = NO;
        [_peekTimer invalidate]; _peekTimer = nil;
        _panStartOrigin = _ball.frame.origin;
    } else if (g.state == UIGestureRecognizerStateChanged) {
        CGPoint tr = [g translationInView:_ball.superview];
        CGRect f = _ball.frame;
        f.origin.x = _panStartOrigin.x + tr.x;
        f.origin.y = _panStartOrigin.y + tr.y;
        _ball.frame = f;
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        CGPoint loc = [g locationInView:_ball.superview];
        [self handleDropAtPoint:loc];
    }
}

- (void)handleDropAtPoint:(CGPoint)pt {
    CGRect sb = [self screenBounds];
    CGRect f = _ball.frame;
    CGFloat winTh = 28.0, ptrTh = 48.0;
    BOOL left = f.origin.x <= winTh || pt.x <= ptrTh;
    BOOL right = (sb.size.width - (f.origin.x + f.size.width)) <= winTh || pt.x >= sb.size.width - ptrTh;
    int edge = 0; // 1 left 2 right 3 top 4 bottom
    if (left || right) {
        if (left && right) edge = (f.origin.x + f.size.width / 2.0) < sb.size.width / 2.0 ? 1 : 2;
        else edge = left ? 1 : 2;
    } else {
        BOOL top = f.origin.y <= winTh || pt.y <= ptrTh;
        BOOL bottom = (sb.size.height - (f.origin.y + f.size.height)) <= winTh || pt.y >= sb.size.height - ptrTh;
        if (top || bottom) {
            if (top && bottom) edge = (f.origin.y + f.size.height / 2.0) < sb.size.height / 2.0 ? 3 : 4;
            else edge = top ? 3 : 4;
        }
    }
    if ([MSSettings shared].snapEnabled && edge != 0) {
        CGFloat cs = [self compactSize];
        CGFloat tx = f.origin.x, ty = f.origin.y;
        if (edge == 1) { tx = 0; ty = f.origin.y + f.size.height / 2.0 - cs / 2.0; }
        else if (edge == 2) { tx = sb.size.width - cs; ty = f.origin.y + f.size.height / 2.0 - cs / 2.0; }
        else if (edge == 3) { ty = 0; tx = f.origin.x + f.size.width / 2.0 - cs / 2.0; }
        else { ty = sb.size.height - cs; tx = f.origin.x + f.size.width / 2.0 - cs / 2.0; }
        tx = MAX(0, MIN(tx, sb.size.width - cs));
        ty = MAX(0, MIN(ty, sb.size.height - cs));
        if (!_compact || fabs(tx - f.origin.x) > 0.5 || fabs(ty - f.origin.y) > 0.5) {
            [self animateToCompact:YES target:CGRectMake(tx, ty, cs, cs) persist:YES];
        } else {
            _compact = YES;
            [self savePosition];
            [self refresh];
        }
        return;
    }
    if (_compact) {
        CGRect target = [self clampFrame:CGRectMake(f.origin.x, f.origin.y, [self expandedW], [self expandedH])];
        [self animateToCompact:NO target:target persist:YES];
        return;
    }
    _ball.frame = [self clampFrame:f];
    [self savePosition];
    [self refresh];
}

- (void)onLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [_peekTimer invalidate]; _peekTimer = nil;
    NSArray *items = @[@"返回主界面", _compact ? @"展开悬浮窗" : @"收为小窗", @"重置位置", @"隐藏悬浮窗"];
    __weak MSFloatingBallController *weakSelf = self;
    MSShowChoice(@"MAKASOUNDER 悬浮窗", items, ^(NSInteger idx) {
        MSFloatingBallController *s = weakSelf;
        if (!s) return;
        if (idx == 0) {
            UIViewController *top = MSTopViewController();
            [top dismissViewControllerAnimated:YES completion:nil];
        } else if (idx == 1) {
            if (s->_compact) [s unlock]; else [s collapseToEdge];
        } else if (idx == 2) {
            CGRect sb = [s screenBounds];
            CGFloat w = s->_compact ? [s compactSize] : [s expandedW];
            CGFloat h = s->_compact ? [s compactSize] : [s expandedH];
            CGRect target = CGRectMake(16, sb.size.height / 4.0, w, h);
            [s animateToCompact:s->_compact target:target persist:YES];
        } else if (idx == 3) {
            [s hide];
        }
    });
}

- (void)playerStateChanged { [self refresh]; }
- (void)playerTrackChanged { [self refresh]; }
- (void)playerLyricsChanged { [self refresh]; }
- (void)playerProgressChangedPosition:(double)position duration:(double)duration { [self refresh]; }
@end

@implementation MSFloatingBallView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)setCover:(UIImage *)cover {
    if (_cover == cover) return;
    _cover = cover;
    [self setNeedsDisplay];
}
- (void)setCompact:(BOOL)compact {
    if (_compact == compact) return;
    _compact = compact;
    BOOL hidden = compact;
    _titleLabel.hidden = hidden;
    _artistLabel.hidden = hidden;
    _lyricLabel.hidden = hidden;
    _prevButton.hidden = hidden;
    _playButton.hidden = hidden;
    _nextButton.hidden = hidden;
    _shrinkButton.hidden = hidden;
    [self setNeedsDisplay];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (_compact) return;
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    _titleLabel.frame = CGRectMake(74, 12, w - 74 - 34, 18);
    _artistLabel.frame = CGRectMake(74, 30, w - 74 - 34, 14);
    _lyricLabel.frame = CGRectMake(74, 45, w - 74 - 34, 16);
    CGFloat bw = (w - 74 - 12) / 3.0;
    _prevButton.frame = CGRectMake(70, h - 34, bw - 4, 26);
    _playButton.frame = CGRectMake(70 + bw, h - 34, bw - 4, 26);
    _nextButton.frame = CGRectMake(70 + bw * 2, h - 34, bw - 4, 26);
    _shrinkButton.frame = CGRectMake(w - 31, 5, 26, 26);
    self.shrinkButton.layer.cornerRadius = 13;
}

- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    if (!_compact) {
        UIBezierPath *bg = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, w - 1, h - 1) cornerRadius:14];
        [[UIColor whiteColor] setFill];
        [bg fill];
        [[UIColor colorWithWhite:0.82 alpha:1] setStroke];
        bg.lineWidth = 1;
        [bg stroke];
    }
    CGRect cr = _compact ? CGRectInset(self.bounds, 1.5, 1.5) : CGRectMake(8, (h - 56) / 2.0, 56, 56);
    CGContextSaveGState(ctx);
    UIBezierPath *clip = [UIBezierPath bezierPathWithOvalInRect:cr];
    [clip addClip];
    if (_cover) {
        CGContextSetAlpha(ctx, _compact ? 0.70 : 1.0);
        // aspect-fill
        CGFloat scale = MAX(cr.size.width / _cover.size.width, cr.size.height / _cover.size.height);
        CGFloat dw = _cover.size.width * scale, dh = _cover.size.height * scale;
        [_cover drawInRect:CGRectMake(cr.origin.x + (cr.size.width - dw) / 2.0,
                                      cr.origin.y + (cr.size.height - dh) / 2.0, dw, dh)];
    } else {
        CGContextSetAlpha(ctx, _compact ? 0.62 : 1.0);
        [[UIColor colorWithWhite:0.91 alpha:1] setFill];
        CGContextFillEllipseInRect(ctx, cr);
        [[UIColor colorWithWhite:0.67 alpha:1] setFill];
        UIFont *nf = [UIFont systemFontOfSize:cr.size.width * 0.4];
        NSDictionary *attrs = @{NSFontAttributeName: nf, NSForegroundColorAttributeName: [UIColor colorWithWhite:0.67 alpha:1]};
        NSString *note = @"♪";
        CGSize ns = [note sizeWithAttributes:attrs];
        [note drawAtPoint:CGPointMake(cr.origin.x + (cr.size.width - ns.width) / 2.0,
                                      cr.origin.y + (cr.size.height - ns.height) / 2.0) withAttributes:attrs];
    }
    CGContextRestoreGState(ctx);
    if (_compact) {
        UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(cr, 0.75, 0.75)];
        [[UIColor colorWithWhite:1.0 alpha:0.5] setStroke];
        ring.lineWidth = 1.5;
        [ring stroke];
    }
}
@end
