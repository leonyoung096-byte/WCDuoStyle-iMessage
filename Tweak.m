#import <zlib.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import "RuntimeHook.h"
#import "TopInsetMath.h"
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <sys/stat.h>

static const NSInteger WCDFauxGlassTag = 0x57434447; // 'WCDG'

static inline BOOL WCDIsBelowIOS26(void) {
    return NSProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26;
}

// Visual switches
static IMP WCDOriginalLiquidGlassEnabled;
static IMP WCDOriginalLiquidGlassStateEnabled;
static IMP WCDOriginalCustomTabBarEnabled;
static IMP WCDOriginalLargeNavigationItem;
static IMP WCDOriginalFTSDuoNewStyleEnabled;
static IMP WCDOriginalUsesContactListSearchBarStyle;

// Navigation bar soft-edge backdrop (iOS < 26)
static Class WCDSoftEdgeViewClass;
static SEL WCDBackdropLayerSelector;
static IMP WCDOriginalSoftEdgeInit;
static IMP WCDOriginalSoftEdgeLayout;
static IMP WCDOriginalSoftEdgeRefresh;

// Article bottom glass view (iOS < 26)
static Class WCDBizGlassViewClass;
static SEL WCDBizGlassEffectViewSelector;
static IMP WCDOriginalBizGlassInit;
static IMP WCDOriginalBizGlassLayout;
static IMP WCDOriginalBizGlassSetFrame;

// Glass surfaces & navigation bar items
static Class WCDFallbackContainerClass;
static SEL WCDContentViewsSelector;
static IMP WCDOriginalFallbackLayout;
static IMP WCDOriginalGlassFactory;

static Class WCDBarItemCustomViewClass;
static IMP WCDOriginalBarItemLayout;
static IMP WCDOriginalBarItemDidMove;
static IMP WCDOriginalBarItemIntrinsicSize;
static IMP WCDOriginalBarItemSizeThatFits;

static Class WCDRightTopMenuBtnClass;
static IMP WCDOriginalRightTopMenuLayout;
static IMP WCDOriginalRightTopMenuDidMove;

static Class WCDTabBarClass;
static IMP WCDOriginalTabBarLayout;
static IMP WCDOriginalTabBarSetSelectedItem;
static const NSInteger WCDTabSelectedPillTag = 0x57435450; // 'WCTP'

// Third-party chat input button layout
static Class WCDInputToolViewBarClass;
static Class WCDInputToolViewClass;
static Class WCDDictationIconClass;
static IMP WCDOriginalInputToolBarLayout;
static IMP WCDOriginalNativeGlassLayout;
static IMP WCDOriginalInputToolBarAddSubview;
static IMP WCDOriginalUIButtonSetFrame;
static IMP WCDOriginalDictationSetFrame;
static IMP WCDOriginalLayoutDictationIcon;
static __thread BOOL WCDAdjustingInputButtons;

// Search bar layout
static Class WCDSearchBarClass;
static IMP WCDOriginalSearchBarLayout;
static IMP WCDOriginalAddFriendUpdateSearchBar;
static IMP WCDOriginalWebSearchBarLayout;
static IMP WCDOriginalWebSearchCapsuleEnabled;
static IMP WCDOriginalLegacySearchBarLayout;
static IMP WCDOriginalSearchScreenLayout;
static IMP WCDOriginalSearchLeftItem;
static __thread BOOL WCDMountingSearchNavGlass;
static IMP WCDOriginalBrandSearchHeader;
static IMP WCDOriginalSearchBackdropProgress;
static IMP WCDOriginalAddFriendNavigationColor;
static IMP WCDOriginalAddFriendListColor;


static IMP WCDOriginalContactsImportCellLayout;
static IMP WCDOriginalAddFriendSyncBackground;
static IMP WCDOriginalSidebarPush;
static IMP WCDOriginalSidebarSnapshot;
static IMP WCDOriginalMiniTaskPush;
static IMP WCDOriginalMiniTaskSnapshot;
typedef struct {
    __unsafe_unretained UIImage *page;
    CGRect navigationRect;
    CGRect tabBarRect;
} WCDSidebarCapture;
static __thread WCDSidebarCapture *WCDCurrentSidebarCapture;

// Table cell -text forwarding shim
static IMP WCDOriginalUIViewForwardingTarget;

// Top safe-area layout (iOS < 26)
static Class WCDUiUtil;
static BOOL WCDHasMainWindow;
static __thread void *WCDPageContext;
static __thread BOOL WCDMeasuringStatus;
static IMP WCDOriginalStatus, WCDOriginalContent, WCDOriginalSafeTop;
static IMP WCDOriginalTranslucent, WCDOriginalPageStatus;

#pragma mark - Glass Surface

@interface WCDFauxGlassView : UIView
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) UIView *tintOverlay;
@property (nonatomic, strong) CAShapeLayer *borderLayer;
@property (nonatomic, assign) CGFloat glassCornerRadius;
@property (nonatomic, assign) BOOL usesNativeGlassEffect;
@property (nonatomic, assign) BOOL strongBorder;
@property (nonatomic, assign) BOOL hideBorder;
@property (nonatomic, strong) CAGradientLayer *gradientBorderLayer;
- (void)updateGlassAppearance;
@end

static BOOL WCDForceBlurNextGlass = NO;


// fix96: WCPulse crash (crash_2612071041) is an unrecognized
// +[UIColor colorFromHexString:] exception. Provide it.
@interface UIColor (WCDHexColor)
+ (UIColor *)colorFromHexString:(NSString *)hex;
@end
@implementation UIColor (WCDHexColor)
+ (UIColor *)colorFromHexString:(NSString *)hex {
    if (![hex isKindOfClass:NSString.class]) return UIColor.clearColor;
    NSString *value = [[hex stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet]
        stringByReplacingOccurrencesOfString:@"#" withString:@""];
    unsigned long long rgb = 0;
    if (![[NSScanner scannerWithString:value] scanHexLongLong:&rgb]) {
        return UIColor.clearColor;
    }
    if (value.length == 8) {
        return [UIColor colorWithRed:((rgb >> 24) & 0xFF) / 255.0
                               green:((rgb >> 16) & 0xFF) / 255.0
                                blue:((rgb >> 8) & 0xFF) / 255.0
                               alpha:(rgb & 0xFF) / 255.0];
    }
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1];
}
@end

@implementation WCDFauxGlassView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.tag = WCDFauxGlassTag;
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.clipsToBounds = NO;

        UIVisualEffect *effect = nil;
        // fix76: UIGlassEffect renders solid black inside the menu
        // overlay window (all backgrounds already transparent, debug
        // 1797153956). Menu glass uses classic blur material instead.
        BOOL forceBlur = WCDForceBlurNextGlass;
        WCDForceBlurNextGlass = NO;
        if (!forceBlur && !WCDIsBelowIOS26()) {
            Class nativeGlassCls = NSClassFromString(@"UIGlassEffect");
            if (nativeGlassCls) {
                SEL factory = sel_registerName("effectWithStyle:");
                id nativeGlass = [nativeGlassCls respondsToSelector:factory]
                    ? ((id (*)(id, SEL, NSInteger))objc_msgSend)(nativeGlassCls, factory, 0)
                    : nil;
                if ([nativeGlass isKindOfClass:UIVisualEffect.class]) {
                    effect = (UIVisualEffect *)nativeGlass;
                    _usesNativeGlassEffect = YES;
                }
            }
        }
        if (!effect && forceBlur && !WCDIsBelowIOS26()) {
            // Native liquid glass, clear style (halfway slider look).
            Class glassCls = NSClassFromString(@"UIGlassEffect");
            SEL factory = sel_registerName("effectWithStyle:");
            if (glassCls && [glassCls respondsToSelector:factory]) {
                id glass = ((id (*)(id, SEL, NSInteger))objc_msgSend)(glassCls, factory, 1);
                if ([glass isKindOfClass:UIVisualEffect.class]) effect = glass;
            }
        }
        if (!effect) {
            effect = [UIBlurEffect effectWithStyle:forceBlur
                ? UIBlurEffectStyleSystemUltraThinMaterialDark
                : UIBlurEffectStyleSystemUltraThinMaterial];
        }

        _blurView = [[UIVisualEffectView alloc] initWithEffect:effect];
        _blurView.userInteractionEnabled = NO;
        _blurView.clipsToBounds = YES;
        _blurView.layer.cornerCurve = kCACornerCurveContinuous;
        [self addSubview:_blurView];

        if (!_usesNativeGlassEffect) {
            _tintOverlay = [[UIView alloc] initWithFrame:CGRectZero];
            _tintOverlay.userInteractionEnabled = NO;
            _tintOverlay.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
                if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                    return [UIColor colorWithWhite:0.18 alpha:0.34];
                }
                return [UIColor colorWithWhite:1.0 alpha:0.46];
            }];
            [_blurView.contentView addSubview:_tintOverlay];

            _borderLayer = [CAShapeLayer layer];
            _borderLayer.fillColor = UIColor.clearColor.CGColor;
            [self.layer addSublayer:_borderLayer];
        }

        [self updateGlassAppearance];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    if (CGRectIsEmpty(bounds)) return;

    CGFloat radius = self.glassCornerRadius > 0.0
        ? MIN(self.glassCornerRadius, MIN(bounds.size.width, bounds.size.height) * 0.5)
        : MIN(bounds.size.width, bounds.size.height) * 0.5;

    _blurView.frame = bounds;
    if (_blurView.layer.cornerRadius != radius) {
        _blurView.layer.cornerRadius = radius;
        if (_usesNativeGlassEffect) {
            Class radiusClass = NSClassFromString(@"UICornerRadius");
            Class configurationClass = NSClassFromString(@"UICornerConfiguration");
            SEL makeRadius = sel_registerName("fixedRadius:");
            SEL makeConfiguration = sel_registerName("configurationWithRadius:");
            SEL setConfiguration = sel_registerName("setCornerConfiguration:");
            if ([radiusClass respondsToSelector:makeRadius] &&
                [configurationClass respondsToSelector:makeConfiguration] &&
                [_blurView respondsToSelector:setConfiguration]) {
                id fixed = ((id (*)(id, SEL, CGFloat))objc_msgSend)(radiusClass, makeRadius, radius);
                id configuration = ((id (*)(id, SEL, id))objc_msgSend)(configurationClass, makeConfiguration, fixed);
                if (configuration) ((void (*)(id, SEL, id))objc_msgSend)(_blurView, setConfiguration, configuration);
            }
        }
    }

    if (!_usesNativeGlassEffect) {
        _tintOverlay.frame = _blurView.bounds;

        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.25, 0.25)
                                                        cornerRadius:radius];
        _borderLayer.frame = bounds;
        _borderLayer.path = path.CGPath;
        _borderLayer.lineWidth = _strongBorder ? 1.0 : 1.0 / MAX(UIScreen.mainScreen.scale, 2.0);
        if (_strongBorder) {
            // Apple liquid-glass rim: specular gradient, bright at top,
            // fading mid, soft return at bottom, masked to the outline.
            if (!_gradientBorderLayer) {
                _gradientBorderLayer = [CAGradientLayer layer];
                _gradientBorderLayer.colors = @[
                    (id)[UIColor colorWithWhite:1 alpha:0.14].CGColor,
                    (id)[UIColor colorWithWhite:1 alpha:0.08].CGColor,
                    (id)[UIColor colorWithWhite:1 alpha:0.06].CGColor];
                _gradientBorderLayer.locations = @[@0, @0.45, @1];
                _gradientBorderLayer.startPoint = CGPointMake(0.5, 0);
                _gradientBorderLayer.endPoint = CGPointMake(0.5, 1);
                [self.layer addSublayer:_gradientBorderLayer];
            }
            _gradientBorderLayer.frame = bounds;
            CAShapeLayer *mask = [CAShapeLayer layer];
            mask.path = path.CGPath;
            mask.fillColor = UIColor.clearColor.CGColor;
            mask.strokeColor = UIColor.whiteColor.CGColor;
            mask.lineWidth = 1.0;
            _gradientBorderLayer.mask = mask;
            _borderLayer.strokeColor = UIColor.clearColor.CGColor;
        }

        self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius].CGPath;
    }
    [self updateGlassAppearance];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self updateGlassAppearance];
}

- (void)updateGlassAppearance {
    if (_usesNativeGlassEffect) return;
    BOOL isDark = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    _borderLayer.hidden = _hideBorder;
    if (_gradientBorderLayer) _gradientBorderLayer.hidden = _hideBorder;
    _borderLayer.strokeColor = _strongBorder
        ? [UIColor colorWithWhite:1.0 alpha:isDark ? 0.55 : 0.9].CGColor
        : (isDark
            ? [UIColor colorWithWhite:1.0 alpha:0.20].CGColor
            : [UIColor colorWithWhite:1.0 alpha:0.82].CGColor);
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = isDark ? 0.28f : 0.08f;
    self.layer.shadowRadius = 7.0;
    self.layer.shadowOffset = CGSizeMake(0.0, 2.0);
}

@end

static BOOL WCDContainsVisualEffectView(UIView *view, int depth) {
    if (!view || depth > 3 || view.hidden || view.alpha < 0.01) return NO;
    if ([view isKindOfClass:WCDFauxGlassView.class]) return YES;
    if ([view isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)view).effect) return YES;
    for (UIView *sub in view.subviews) {
        if (WCDContainsVisualEffectView(sub, depth + 1)) return YES;
    }
    return NO;
}

static WCDFauxGlassView *WCDOwnedGlass(UIView *host) {
    for (UIView *child in host.subviews) {
        if ([child isKindOfClass:WCDFauxGlassView.class] && child.tag == WCDFauxGlassTag) {
            return (WCDFauxGlassView *)child;
        }
    }
    return nil;
}

// Theme conflict fix: hide foreign (theme) glass so DuoStyle's glass takes over.
// ThemeBox's glass is TBLiquidGlassView (custom class, NOT UIVisualEffectView),
// which is why fix2 missed it. Never hides DuoStyle's own glass,
// and never touches message bubbles (DuoStyle does not hook them at all).
static void WCDHideForeignGlassViews(UIView *host, int depth) {
    if (!host || depth > 3) return;
    static Class tbGlassClass = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        tbGlassClass = NSClassFromString(@"TBLiquidGlassView");
    });
    for (UIView *sub in host.subviews) {
        if ([sub isKindOfClass:WCDFauxGlassView.class]) continue;
        BOOL isForeignGlass = NO;
        if ([sub isKindOfClass:UIVisualEffectView.class] && ((UIVisualEffectView *)sub).effect) {
            isForeignGlass = YES;
        } else if (tbGlassClass && [sub isKindOfClass:tbGlassClass]) {
            isForeignGlass = YES;
        }
        if (isForeignGlass) {
            if (!sub.hidden) sub.hidden = YES;
            if (sub.alpha != 0.0) sub.alpha = 0.0;
        }
        WCDHideForeignGlassViews(sub, depth + 1);
    }
}

static WCDFauxGlassView *WCDAttachFauxGlass(UIView *host, CGRect targetFrame, CGFloat cornerRadius) {
    if (!host || CGRectIsEmpty(targetFrame)) return nil;
    WCDFauxGlassView *glass = WCDOwnedGlass(host);
    if (!glass) {
        // Forcefully take over: hide the theme's glass instead of giving up.
        WCDHideForeignGlassViews(host, 0);
        glass = [[WCDFauxGlassView alloc] initWithFrame:targetFrame];
        [host insertSubview:glass atIndex:0];
    } else {
        // Re-hide any theme glass ThemeBox may have re-added.
        WCDHideForeignGlassViews(host, 0);
    }
    if (glass.glassCornerRadius != cornerRadius) {
        glass.glassCornerRadius = cornerRadius;
        [glass setNeedsLayout];
    }
    if (!CGRectEqualToRect(glass.frame, targetFrame)) {
        glass.frame = targetFrame;
    }
    if (host.subviews.firstObject != glass) {
        [host sendSubviewToBack:glass];
    }
    return glass;
}

#pragma mark - Visual Switches

static BOOL WCDHookReturnYES(id self, SEL selector) {
    return YES;
}

#pragma mark - Shape-Layer Bubble Rendering (fix16)

// fix16: no more pasted images. iMessage does not render bubbles as bitmaps.
// ChatKit (iOS 17 headers) describes a bubble as a descriptor — orientation,
// corners, tail shape, balloon shape, colour — and CKColoredBalloonView draws
// it as a mask (the silhouette) plus a flat colour/gradient fill; tailed
// balloons elsewhere in ChatKit are bezier paths (balloonCornerRadius /
// balloonTailHeight / balloonTailRadius / balloonTailWidth) rendered through
// CAShapeLayer. So DuoStyle now draws the bubble the same way: a CAShapeLayer
// whose path is a rounded rect + tail, computed from the view's real bounds
// at layout time and filled flat. Any height renders exactly — there is
// nothing to stretch, so multi-line bubbles cannot taper. Geometry measured
// from the theme's own PNGs: corner radius 18pt, sender tail bottom-right,
// receiver tail top-left. The original bitmap is left in place underneath
// (layout / highlight / reuse behave exactly as before); the opaque shape
// paints over it, and the shape's silhouette covers the bitmap's.

static void WCDAvgColorOfCGImage(CGImageRef cg, CGFloat *r, CGFloat *g, CGFloat *b) {
    *r = *g = *b = -1;
    if (!cg) return;
    if (CGImageGetWidth(cg) > 2048 || CGImageGetHeight(cg) > 2048) return;
    unsigned char px[4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return;
    CGContextDrawImage(ctx, CGRectMake(0, 0, 1, 1), cg);
    CGContextRelease(ctx);
    *r = px[0]; *g = px[1]; *b = px[2];
}

static void WCDAvgColorOfImage(UIImage *img, CGFloat *r, CGFloat *g, CGFloat *b) {
    if (!img) { *r = *g = *b = -1; return; }
    WCDAvgColorOfCGImage(img.CGImage, r, g, b);
}

static BOOL WCDIsDarkMode(void) {
    return UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

// fix15: his WeChat is always dark mode, but that need not equal the system
// appearance — WeChat has its own dark setting. mainScreen.traitCollection
// reports the system, so a light system + dark WeChat would have picked the
// near-white light receiver. Read the view's own trait collection first
// (it follows WeChat's forced appearance), then the key window's, and only
// then fall back to the screen.
static BOOL WCDIsDarkModeForView(UIView *view) {
    if (view) {
        UIUserInterfaceStyle s = view.traitCollection.userInterfaceStyle;
        if (s == UIUserInterfaceStyleDark) return YES;
        if (s == UIUserInterfaceStyleLight) return NO;
    }
    UIWindow *key = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isKeyWindow) { key = w; break; }
        }
        if (key) break;
    }
    if (key) {
        UIUserInterfaceStyle s = key.traitCollection.userInterfaceStyle;
        if (s == UIUserInterfaceStyleDark) return YES;
        if (s == UIUserInterfaceStyleLight) return NO;
    }
    return WCDIsDarkMode();
}

static void WCDLogImageRequest(NSString *line) {
    static dispatch_once_t once;
    static NSFileHandle *handle = nil;
    dispatch_once(&once, ^{
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"WCDImageLog.txt"];
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
        [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:path];
    });
    if (!handle) return;
    @try {
        [handle seekToEndOfFile];
        [handle writeData:[[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
    } @catch (NSException *e) {}
}

// fix21: trace the theme's actual silhouette instead of hand-drawing arcs
// and tails. The theme PNGs were traced with marching squares (threshold
// 128) and simplified to 48/43 points; the runtime maps the PNG-space
// contour through the theme's 9-patch (18pt caps) to the view's real size.
// This reproduces the theme's effect AND size exactly: the shallow
// elliptical corners, the 2-5pt insets on every side, and the tails —
// including the concave notches between tail and body, which no hand-drawn
// path can get right (the sender tail is a separate flick below y=103px,
// the receiver tail a separate flick above y=18px; per-row min/max would
// fill those notches and turn the tails into fat corners). Verified in
// Python: traced path vs stretched theme PNG differs by 0.18-0.88% of
// pixels (only the antialiased edge ring) at 263x40, 77x60, 50x40, 60x40,
// 89x40 and 256x147.
#import "bubbles/wcdbubble_profiles.h"

static inline CGFloat WCDMapContourX(CGFloat px, CGFloat W) {
    if (px <= 54) return px / 3.0;
    if (px >= 119) return W - (173 - px) / 3.0;
    return 18 + (px - 54) * (W - 36) / 65.0;
}
static inline CGFloat WCDMapContourY(CGFloat py, CGFloat H) {
    if (py <= 54) return py / 3.0;
    if (py >= 66) return H - (120 - py) / 3.0;
    return 18 + (py - 54) * (H - 36) / 12.0;
}

// The bubble's visible shape. Tiny bubbles (caps do not fit) get a plain
// rounded rect; everything else gets the traced theme silhouette.
static CGPathRef WCDBubblePath(CGRect r, BOOL sender) {
    CGFloat W = r.size.width, H = r.size.height;
    CGFloat R = MIN(18.0, MIN(W, H) / 2.0);
    UIBezierPath *p = [UIBezierPath bezierPath];
    if (W < 44 || H < 34) {
        [p moveToPoint:CGPointMake(r.origin.x + R, r.origin.y)];
        [p addLineToPoint:CGPointMake(r.origin.x + W - R, r.origin.y)];
        [p addArcWithCenter:CGPointMake(r.origin.x + W - R, r.origin.y + R) radius:R startAngle:-M_PI_2 endAngle:0 clockwise:YES];
        [p addLineToPoint:CGPointMake(r.origin.x + W, r.origin.y + H - R)];
        [p addArcWithCenter:CGPointMake(r.origin.x + W - R, r.origin.y + H - R) radius:R startAngle:0 endAngle:M_PI_2 clockwise:YES];
        [p addLineToPoint:CGPointMake(r.origin.x + R, r.origin.y + H)];
        [p addArcWithCenter:CGPointMake(r.origin.x + R, r.origin.y + H - R) radius:R startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
        [p addLineToPoint:CGPointMake(r.origin.x, r.origin.y + R)];
        [p addArcWithCenter:CGPointMake(r.origin.x + R, r.origin.y + R) radius:R startAngle:M_PI endAngle:-M_PI_2 clockwise:YES];
        [p closePath];
        return CGPathCreateCopy(p.CGPath);
    }
    const float *c = sender ? WCDBubbleSenderContour : WCDBubbleReceiverContour;
    int n = sender ? WCDBubbleSenderContour_COUNT : WCDBubbleReceiverContour_COUNT;
    for (int i = 0; i < n; i++) {
        CGFloat vx = WCDMapContourX(c[2 * i], W);
        CGFloat vy = WCDMapContourY(c[2 * i + 1], H);
        vx = MAX(0, MIN(W, vx));
        vy = MAX(0, MIN(H, vy));
        CGPoint pt = CGPointMake(r.origin.x + vx, r.origin.y + vy);
        if (i == 0) [p moveToPoint:pt];
        else [p addLineToPoint:pt];
    }
    [p closePath];
    return CGPathCreateCopy(p.CGPath);
}

// fix37: long messages are split into cells; each cell's bubble background
// is a slice of the 171x120 image (top ~171x90, middle 171x6 strips, bottom
// slice), so the 171x120 gate never fired and long messages kept the
// default bubble. A cap is the traced contour with one cap cut off and the
// edge closed straight, so stacked slices join seamlessly: top keeps the
// tail/top corners and gets a flat bottom, bottom keeps the bottom corners
// (+ sender tail) and gets a flat top. Verified in Python first: the three
// stacked pieces render as one continuous bubble with no visible seam.
static void WCDBubbleSideX(CGFloat W, BOOL sender, CGFloat *leftOut, CGFloat *rightOut);

// fix47: for a long SENDER message the tail moves to the top so it aligns
// with the avatar (which sits at the top of the first chunk). The sender
// contour's tail is at the bottom-right; flipY mirrors the contour
// vertically (py -> 120 - py) so the tail lands at the top-right and the
// bottom cap becomes plain rounded corners. Receiver already has its tail
// at the top-left, so it never flips. The flipped contour's side x is
// identical to the original's, so the middle strips join seamlessly.
// fix54: a short cap must share the middle strips' canonical sides, not
// span the full width — the middle is inset to the canonical side x
// (sender right ~279 at W=284), so a full-width 30pt bottom cap juts
// out ~5pt past the middle on the right and reads as a separate piece
// (screenshots 09:28, BOOT fix53). The cap rect is inset to the same
// sides; only the outer corners are rounded, the cut edge stays straight.
static void WCDBubbleSideX(CGFloat W, BOOL sender, CGFloat *leftOut, CGFloat *rightOut);

static CGPathRef WCDBubbleCapPath(CGRect r, BOOL sender, BOOL cutBottom, BOOL flipY) {
    CGFloat W = r.size.width, H = r.size.height;
    // fix51: a short cap used to fall back to a FULL rounded rect, which
    // rounds the cut edge too. A 30pt bottom cap (last line of a long
    // message, e.g. "小伙伴～ @所有人") then looked like a separate pill
    // with rounded top corners and a visible gap above it (dump
    // 1796689906: bottom cap 284x30, cell y=924 directly under the last
    // middle chunk, yet visibly detached). A cap must keep its cut edge
    // straight: top cap rounds only the top corners, bottom cap only
    // the bottom corners.
    if (W < 44 || H < 40) {
        CGFloat R = MIN(18.0, MIN(W, H) / 2.0);
        UIRectCorner corners = cutBottom ? (UIRectCornerTopLeft | UIRectCornerTopRight)
                                         : (UIRectCornerBottomLeft | UIRectCornerBottomRight);
        CGFloat cl = 0, cr = W;
        WCDBubbleSideX(W, sender, &cl, &cr);
        CGRect capRect = CGRectMake(r.origin.x + cl, r.origin.y, cr - cl, H);
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:capRect byRoundingCorners:corners cornerRadii:CGSizeMake(R, R)];
        return CGPathCreateCopy(p.CGPath);
    }
    const float *c = sender ? WCDBubbleSenderContour : WCDBubbleReceiverContour;
    int n = sender ? WCDBubbleSenderContour_COUNT : WCDBubbleReceiverContour_COUNT;
    CGPoint mapped[64];
    BOOL keep[64];
    int nKeep = 0;
    for (int i = 0; i < n; i++) {
        CGFloat px = c[2 * i], py = c[2 * i + 1];
        if (flipY) py = 120.0 - py;
        CGFloat vx = WCDMapContourX(px, W);
        CGFloat vy = WCDMapContourY(py, H);
        vx = MAX(0, MIN(W, vx));
        vy = MAX(0, MIN(H, vy));
        mapped[i] = CGPointMake(r.origin.x + vx, r.origin.y + vy);
        keep[i] = cutBottom ? (py < 66) : (py > 54);
        if (keep[i]) nKeep++;
    }
    if (nKeep < 3) {
        // Degenerate contour: same rule as the small-cap fallback —
        // keep the cut edge straight, round only the outer corners,
        // and share the middle strips' canonical sides (fix54).
        CGFloat R = MIN(18.0, MIN(W, H) / 2.0);
        UIRectCorner corners = cutBottom ? (UIRectCornerTopLeft | UIRectCornerTopRight)
                                         : (UIRectCornerBottomLeft | UIRectCornerBottomRight);
        CGFloat cl = 0, cr = W;
        WCDBubbleSideX(W, sender, &cl, &cr);
        CGRect capRect = CGRectMake(r.origin.x + cl, r.origin.y, cr - cl, H);
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:capRect byRoundingCorners:corners cornerRadii:CGSizeMake(R, R)];
        return CGPathCreateCopy(p.CGPath);
    }
    int start = 0;
    for (int i = 0; i < n; i++) {
        if (keep[i] && !keep[(i - 1 + n) % n]) { start = i; break; }
    }
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat edgeY = cutBottom ? (r.origin.y + H) : r.origin.y;
    CGPoint firstPt = CGPointZero, lastPt = CGPointZero;
    for (int k = 0; k < nKeep; k++) {
        CGPoint pt = mapped[(start + k) % n];
        if (k == 0) { [p moveToPoint:pt]; firstPt = pt; }
        else [p addLineToPoint:pt];
        lastPt = pt;
    }
    // Close along the straight cut edge: from the last chain point to the
    // edge on its side, across, then back to the first chain point.
    // (Appending right-then-left regardless of chain direction bowties.)
    // fix39: use the canonical side x (same values the middle strips use)
    // for the closing edge, not the chain endpoints' own x — the top and
    // bottom caps' endpoints differ by ~0.06pt, and that hairline step
    // shows as a bump when zoomed in. All three pieces must share exactly
    // the same sides.
    CGFloat canonLeft = 0, canonRight = W;
    WCDBubbleSideX(W, sender, &canonLeft, &canonRight);
    CGFloat lastEdgeX = (lastPt.x > firstPt.x) ? canonRight : canonLeft;
    CGFloat firstEdgeX = (lastPt.x > firstPt.x) ? canonLeft : canonRight;
    [p addLineToPoint:CGPointMake(lastEdgeX, edgeY)];
    [p addLineToPoint:CGPointMake(firstEdgeX, edgeY)];
    [p closePath];
    return CGPathCreateCopy(p.CGPath);
}

// fix38: the middle strips of a split long message are NOT full-width —
// the theme bubble is inset from the view edges (receiver left ~4.6pt,
// sender right ~5pt). A full-width middle rectangle sticks out past the
// caps' sides and leaves a visible step at every joint ("中间不平整").
// The side x-range is the top cap's closing-edge endpoints, computed from
// the same traced contour, so the three pieces share exactly the same sides.
static void WCDBubbleSideX(CGFloat W, BOOL sender, CGFloat *leftOut, CGFloat *rightOut) {
    const float *c = sender ? WCDBubbleSenderContour : WCDBubbleReceiverContour;
    int n = sender ? WCDBubbleSenderContour_COUNT : WCDBubbleReceiverContour_COUNT;
    BOOL keep[64];
    int nKeep = 0;
    for (int i = 0; i < n; i++) {
        keep[i] = (c[2 * i + 1] < 66);
        if (keep[i]) nKeep++;
    }
    int start = 0;
    for (int i = 0; i < n; i++) {
        if (keep[i] && !keep[(i - 1 + n) % n]) { start = i; break; }
    }
    CGFloat firstX = 0, lastX = 0;
    for (int k = 0; k < nKeep; k++) {
        int idx = (start + k) % n;
        CGFloat x = WCDMapContourX(c[2 * idx], W);
        x = MAX(0, MIN(W, x));
        if (k == 0) firstX = x;
        if (k == nKeep - 1) lastX = x;
    }
    *leftOut = MIN(firstX, lastX);
    *rightOut = MAX(firstX, lastX);
}

static CGPathRef WCDBubbleSlicePath(CGRect r, BOOL sender, int sliceKind, BOOL flipY) {
    if (sliceKind == 2) {
        CGFloat left = 0, right = r.size.width;
        WCDBubbleSideX(r.size.width, sender, &left, &right);
        CGRect mid = CGRectMake(r.origin.x + left, r.origin.y, MAX(0, right - left), r.size.height);
        UIBezierPath *p = [UIBezierPath bezierPathWithRect:mid];
        return CGPathCreateCopy(p.CGPath);
    }
    if (sliceKind == 1) return WCDBubbleCapPath(r, sender, YES, flipY);
    if (sliceKind == 3) return WCDBubbleCapPath(r, sender, NO, flipY);
    return WCDBubblePath(r, sender);
}

static UIColor *WCDBubbleFillColor(BOOL sender, BOOL dark) {
    if (sender) return [UIColor colorWithRed:0 green:145 / 255.0 blue:1.0 alpha:1.0]; // theme blue #0091FF
    if (dark) return [UIColor colorWithWhite:38 / 255.0 alpha:1.0]; // #262626
    return [UIColor colorWithRed:233 / 255.0 green:233 / 255.0 blue:235 / 255.0 alpha:1.0]; // #E9E9EB
}

static const char kWCDBubbleSenderKey;
static const char kWCDBubbleForceDarkKey;
static const char kWCDBubbleSliceKey;
static const char kWCDBubbleFlipKey;
// fix50 caches (per-cell view lookups). A chat cell lays out on every
// scroll/reuse, and the avatar move used to re-walk the whole subtree
// three times per layout (sliceKind, avatar, bubble container). Cache
// the three views on the cell; each is validated with
// isDescendantOfView: before use, so a reused/rebuilt cell re-walks
// once and re-caches instead of trusting a stale pointer.
static const char kWCDBubbleViewKey;
static const char kWCDAvatarViewKey;
static const char kWCDBubbleContainerKey;

static CAShapeLayer *WCDBubbleShapeLayer(UIView *view) {
    for (CALayer *sub in view.layer.sublayers) {
        if ([sub isKindOfClass:CAShapeLayer.class] && [@"WCDBubbleShape" isEqualToString:sub.name]) {
            return (CAShapeLayer *)sub;
        }
    }
    return nil;
}

// fix31: sender = contour direction (sender contour has the bottom-right
// tail, receiver the top-left tail). forceDark = fill as a grey card
// (#262626 dark / #E9E9EB light) instead of the sender blue. Cards need
// both split: a sender file/location card keeps the dark grey fill but
// takes the sender contour, or its tail points the wrong way (fix30 gave
// the sender file the receiver tail at the top-left).
// fix37: sliceKind picks the path for a split long message: 0 = full bubble,
// 1 = top cap, 2 = middle rectangle, 3 = bottom cap. It is stored with the
// view so layout rebuilds use the same piece, not the full bubble.
// fix47: flipY moves a long sender message's tail to the top (it aligns
// with the avatar, which sits at the top of the first chunk). Only long
// sender slices flip; a full single bubble keeps its tail at the bottom,
// and receiver already has its tail at the top-left. flipY is stored with
// the view so a shape attached by an older build rebuilds.
// fix52: no more overlay. The shape layer used to sit ON TOP of the
// original bitmap (which was then cleared) — the user asked for a
// standalone new material instead. Now the traced contour is RENDERED
// into a fresh bitmap at the view's exact size and that bitmap BECOMES
// the layer contents (set via the original setContents: IMP, so the
// hook does not re-enter). Nothing is overlaid on the original; the
// original is replaced outright. Rendered images are cached in an
// NSCache keyed by pixel size + sender/forceDark/slice/flip/dark, so a
// size seen before is a dictionary lookup, not a re-render.
static const char kWCDBubbleRenderKey;

// Forward declaration: the render functions (defined before the hook
// installation) set the layer contents through the original setContents:
// IMP so the hook does not re-enter. The IMP itself is captured at
// install time, below.
static IMP WCDOriginalLayerSetContents;

static NSCache *WCDImageCache(void) {
    static NSCache *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.name = @"WCDuoStyleBubbleImages";
        cache.countLimit = 128;
    });
    return cache;
}

static CGImageRef WCDRenderBubbleCGImage(CGRect bounds, BOOL sender, BOOL forceDark, int sliceKind, BOOL flipY, BOOL dark) {
    CGFloat scale = [UIScreen mainScreen].scale;
    if (scale < 1) scale = 2.0;
    size_t pw = (size_t)round(bounds.size.width * scale);
    size_t ph = (size_t)round(bounds.size.height * scale);
    if (pw < 1 || ph < 1) return NULL;
    NSString *key = [NSString stringWithFormat:@"%zux%zu_%d_%d_%d_%d_%d", pw, ph, sender, forceDark, sliceKind, flipY, dark];
    CGImageRef cached = (__bridge CGImageRef)[WCDImageCache() objectForKey:key];
    if (cached) return CGImageRetain(cached);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, pw, ph, 8, 0, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;
    // fix56: the bitmap context is Core Graphics coordinates (origin
    // bottom-left, y up) but every path point is UIKit coordinates
    // (origin top-left, y down). Without a flip the rendered image comes
    // out vertically mirrored: the sender tail lands top-right instead of
    // bottom-right, the receiver tail bottom-left instead of top-left,
    // and a bottom cap's rounded corners end up on its top edge so a long
    // message still reads as three separate pieces (screenshots 09:50,
    // BOOT fix55 — the shapes were right, the image was upside down).
    // Flip the context to UIKit coordinates before drawing.
    CGContextTranslateCTM(ctx, 0, ph);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextScaleCTM(ctx, scale, scale);
    CGPathRef path = WCDBubbleSlicePath(bounds, sender, sliceKind, flipY);
    CGContextAddPath(ctx, path);
    CGPathRelease(path);
    UIColor *fill = WCDBubbleFillColor(forceDark ? NO : sender, dark);
    CGContextSetFillColorWithColor(ctx, fill.CGColor);
    CGContextFillPath(ctx);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (img) [WCDImageCache() setObject:(__bridge id)img forKey:key];
    return img;
}

static void WCDSetBubbleImage(UIView *view, BOOL sender, BOOL forceDark, int sliceKind, NSString *source) {
    // fix53: never render into a hidden view. File/location cells carry a
    // second, hidden YYAsyncImageView (the pressed/highlight variant) that
    // sits ON TOP of the content view in z-order (dump 1796689906: the
    // hidden view is listed after the content view). Rendering an opaque
    // bubble into it makes the long-press state show an empty dark
    // bubble — the filename/map underneath is covered. Leave the hidden
    // view's original (semi-transparent) bitmap alone. If we rendered
    // into it before (fix52), clear the stale image and the stored keys
    // so the content shows through; the original is restored on the
    // next cell reconfiguration.
    if (view.hidden) {
        NSNumber *stored = objc_getAssociatedObject(view, &kWCDBubbleSenderKey);
        if (stored) {
            objc_setAssociatedObject(view, &kWCDBubbleSenderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kWCDBubbleForceDarkKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kWCDBubbleSliceKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kWCDBubbleFlipKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &kWCDBubbleRenderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((void (*)(id, SEL, id))WCDOriginalLayerSetContents)(view.layer, @selector(setContents:), nil);
        }
        return;
    }
    CGRect bounds = view.bounds;
    if (bounds.size.width < 10 || bounds.size.height < 10) return;
    BOOL flipY = (sender && sliceKind != 0);
    BOOL dark = WCDIsDarkModeForView(view);
    NSString *renderKey = [NSString stringWithFormat:@"%.1f,%.1f,%d,%d,%d,%d,%d",
                           bounds.size.width, bounds.size.height, sender, forceDark, sliceKind, flipY, dark];
    NSString *storedKey = objc_getAssociatedObject(view, &kWCDBubbleRenderKey);
    // A shape layer left by an older build must go: nothing overlays now.
    CAShapeLayer *shape = WCDBubbleShapeLayer(view);
    if (shape) [shape removeFromSuperlayer];
    if (storedKey && [storedKey isEqualToString:renderKey]) return; // already this exact image.
    CGImageRef img = WCDRenderBubbleCGImage(bounds, sender, forceDark, sliceKind, flipY, dark);
    if (!img) return;
    // Replace the contents outright via the original IMP (calling the
    // method would re-enter the setContents: hook).
    ((void (*)(id, SEL, id))WCDOriginalLayerSetContents)(view.layer, @selector(setContents:), (__bridge id)img);
    CGImageRelease(img);
    objc_setAssociatedObject(view, &kWCDBubbleSenderKey, @(sender), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kWCDBubbleForceDarkKey, @(forceDark), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kWCDBubbleSliceKey, @(sliceKind), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kWCDBubbleFlipKey, @(flipY), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kWCDBubbleRenderKey, renderKey, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    WCDLogImageRequest([NSString stringWithFormat:@"RENDER %@ %@%@ slice=%d flip=%d frame=%@ dark=%d",
        source, sender ? @"sender" : @"receiver", forceDark ? @" dark" : @"", sliceKind, flipY, NSStringFromCGRect(view.frame), dark]);
    // fix53: the avatar move runs on cell layout, which may not happen
    // again until something else triggers it — nudge the cell to lay out
    // now so the avatar follows the freshly rendered bubble at once.
    for (UIView *v = view.superview; v; v = v.superview) {
        if ([v isKindOfClass:UITableViewCell.class]) { [v setNeedsLayout]; break; }
    }
}

static void WCDRemoveBubbleImage(UIView *view, NSString *source, BOOL clearContents) {
    CAShapeLayer *shape = WCDBubbleShapeLayer(view);
    NSNumber *stored = objc_getAssociatedObject(view, &kWCDBubbleSenderKey);
    if (shape) [shape removeFromSuperlayer];
    if (stored) {
        objc_setAssociatedObject(view, &kWCDBubbleSenderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kWCDBubbleForceDarkKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kWCDBubbleSliceKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kWCDBubbleFlipKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kWCDBubbleRenderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // clearContents only from layout: the view was rendered as a bubble
        // before but no longer qualifies, so the rendered image is stale.
        // From setImage:/setContents: the original IMP already put the new
        // (non-bubble) image in place — clearing it would blank the view.
        if (clearContents) {
            ((void (*)(id, SEL, id))WCDOriginalLayerSetContents)(view.layer, @selector(setContents:), nil);
        }
        WCDLogImageRequest([NSString stringWithFormat:@"REMOVE %@ frame=%@", source, NSStringFromCGRect(view.frame)]);
    }
}

// Is this image a text bubble? The 171x120 redesign / 173x120 classic
// bubble bitmaps qualify; sender is the strong-green one, receiver grey.
// fix37: a split long message's slices qualify too (same 171/173 width, any
// height). sliceKind: 0 = full bubble (120 tall), 2 = middle strip (<=12
// tall), 1/3 = top/bottom cap (tall slice; top if the cell has the avatar).
static BOOL WCDBubbleKindOfImage(UIImage *img, BOOL *senderOut, int *sliceKindOut) {
    if (!img || !img.CGImage) return NO;
    size_t w = CGImageGetWidth(img.CGImage);
    size_t h = CGImageGetHeight(img.CGImage);
    if (!(w == 171 || w == 173 || (w == 150 && h == 150))) return NO;
    CGFloat r, g, b;
    WCDAvgColorOfImage(img, &r, &g, &b);
    if (r < 0) return NO;
    if (g > 120 && r < 80) { *senderOut = YES; }
    else if (fabs(r - g) < 25 && fabs(g - b) < 25) { *senderOut = NO; }
    else return NO;
    if (sliceKindOut) *sliceKindOut = (h == 120 || h == 150) ? 0 : (h <= 12) ? 2 : -1;
    return YES;
}

// fix37: only the first (top) chunk of a split long message carries the
// avatar; the other chunks don't. A tall slice with an avatar is the top
// cap, without one it's the bottom cap.
static BOOL WCDCellHasAvatar(UIView *view) {
    for (UIView *v = view.superview; v; v = v.superview) {
        if ([NSStringFromClass(v.class) hasSuffix:@"CellView"]) {
            for (UIView *sub in v.subviews) {
                if ([NSStringFromClass(sub.class) rangeOfString:@"HeadImage"].location != NSNotFound) return YES;
            }
            return NO;
        }
    }
    return NO;
}

// Resolve a tall slice (sliceKind -1) to top (1) or bottom (3) by avatar.
static int WCDResolveSliceKind(int sliceKind, UIView *view) {
    if (sliceKind != -1) return sliceKind;
    return WCDCellHasAvatar(view) ? 1 : 3;
}

static IMP WCDOriginalYYAsyncSetImage;
static IMP WCDOriginalYYAsyncLayoutSubviews;
static IMP WCDOriginalYYAsyncTraitChanged;

// fix26: the bubble shape applies to text and voice messages only.
// Voice, location, red-packet/transfer and other message types reuse the
// same 171x120 bubble bitmap as their background, so the earlier catch-all
// shaped them too (the location card in his 18:44 screenshot got the
// text-bubble tail). Walk up to the first *CellView ancestor: only
// TextMessageCellView and VoiceMessageCellView get the shape; anything else
// — or no cell at all — is left alone, and a shape left over from an earlier
// build is removed.
// fix30: files, location and the other card messages get the shape too, but
// always dark grey (receiver shape) — he picked 深灰 in the file preview.
// Text/voice/call stay directional (the bitmap colour decides). Kinds:
// 0 = no bubble here, 1 = directional, 2 = dark only.
static int WCDCellBubbleKind(UIView *view) {
    for (UIView *v = view.superview; v; v = v.superview) {
        NSString *name = NSStringFromClass(v.class);
        if ([name hasSuffix:@"CellView"]) {
            if ([name isEqualToString:@"TextMessageCellView"]
                || [name isEqualToString:@"VoiceMessageCellView"]
                || [name isEqualToString:@"StreamMDMessageCellView"]) return 1;
            if ([name rangeOfString:@"Call"].location != NSNotFound) return 1;
            if ([name rangeOfString:@"VoIP"].location != NSNotFound) return 1;
            return 2;
        }
    }
    return 0;
}

// fix31: card cells use the grey bubble bitmap for both directions, so the
// direction comes from the avatar: MMHeadImageView on the right half of the
// cell means an own (sender) message. Avatar x is 9 (other side) or 347
// (own side) in a 402-wide cell, so 100 is a safe split.
static BOOL WCDCellIsSender(UIView *view) {
    for (UIView *v = view.superview; v; v = v.superview) {
        if ([NSStringFromClass(v.class) hasSuffix:@"CellView"]) {
            for (UIView *sub in v.subviews) {
                if ([NSStringFromClass(sub.class) rangeOfString:@"HeadImage"].location != NSNotFound) {
                    return sub.frame.origin.x > 100;
                }
            }
            return NO;
        }
    }
    return NO;
}

static void WCDHookYYAsyncSetImage(id self, SEL selector, UIImage *image) {
    ((void (*)(id, SEL, id))WCDOriginalYYAsyncSetImage)(self, selector, image);
    BOOL sender = NO;
    int sliceKind = 0;
    int cellKind = WCDCellBubbleKind((UIView *)self);
    if (WCDBubbleKindOfImage(image, &sender, &sliceKind) && cellKind) {
        BOOL forceDark = (cellKind == 2);
        if (forceDark) sender = WCDCellIsSender((UIView *)self);
        sliceKind = WCDResolveSliceKind(sliceKind, (UIView *)self);
        // fix55: setImage: just replaced the image with WeChat's bitmap;
        // clear the stored render key so the early-return in
        // WCDSetBubbleImage cannot leave the default in place on reuse.
        objc_setAssociatedObject((UIView *)self, &kWCDBubbleRenderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        WCDSetBubbleImage((UIView *)self, sender, forceDark, sliceKind, @"setImage:");
    } else {
        WCDRemoveBubbleImage((UIView *)self, @"setImage:", NO);
    }
}

static void WCDTryRenderBubble(UIView *view) {
    NSNumber *stored = objc_getAssociatedObject(view, &kWCDBubbleSenderKey);
    if (stored) {
        // This view was rendered as a bubble before: rebuild if the cell
        // still qualifies (bounds may have changed), else drop the
        // rendered image so a stale bubble does not linger on reuse.
        if (WCDCellBubbleKind(view)) {
            NSNumber *storedDark = objc_getAssociatedObject(view, &kWCDBubbleForceDarkKey);
            NSNumber *storedSlice = objc_getAssociatedObject(view, &kWCDBubbleSliceKey);
            WCDSetBubbleImage(view, stored.boolValue, storedDark ? storedDark.boolValue : NO, storedSlice ? storedSlice.intValue : 0, @"layout:");
        } else {
            WCDRemoveBubbleImage(view, @"layout:", YES);
        }
        return;
    }
    // Safety net: the bubble may have arrived without setImage: (async
    // display writes layer.contents directly). Read the contents.
    CGImageRef cg = (__bridge CGImageRef)view.layer.contents;
    if (cg) {
        size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
        if (w == 171 || w == 173 || (w == 150 && h == 150)) {
            CGFloat r, g, b;
            WCDAvgColorOfCGImage(cg, &r, &g, &b);
            BOOL sender = NO, kind = NO;
            if (r >= 0 && g > 120 && g > r + 40) { sender = YES; kind = YES; }
            else if (r >= 0 && fabs(r - g) < 25 && fabs(g - b) < 25) { sender = NO; kind = YES; }
            if (kind) {
                int cellKind = WCDCellBubbleKind(view);
                if (cellKind) {
                    BOOL forceDark = (cellKind == 2);
                    if (forceDark) sender = WCDCellIsSender(view);
                    int sliceKind = (h == 120 || h == 150) ? 0 : (h <= 12) ? 2 : -1;
                    sliceKind = WCDResolveSliceKind(sliceKind, view);
                    WCDSetBubbleImage(view, sender, forceDark, sliceKind, @"layout:contents");
                }
            }
        }
    }
}

static void WCDHookYYAsyncTraitChanged(id self, SEL selector, UITraitCollection *prev) {
    ((void (*)(id, SEL, id))WCDOriginalYYAsyncTraitChanged)(self, selector, prev);
    UIView *view = (UIView *)self;
    NSNumber *stored = objc_getAssociatedObject(view, &kWCDBubbleSenderKey);
    if (stored) {
        // Dark/light changed: the render key includes dark mode, so this
        // re-renders with the new fill; if nothing changed it no-ops.
        NSNumber *storedDark = objc_getAssociatedObject(view, &kWCDBubbleForceDarkKey);
        NSNumber *storedSlice = objc_getAssociatedObject(view, &kWCDBubbleSliceKey);
        WCDSetBubbleImage(view, stored.boolValue, storedDark ? storedDark.boolValue : NO, storedSlice ? storedSlice.intValue : 0, @"trait:");
    }
}

static IMP WCDOriginalYYAsyncDidMove;
static IMP WCDOriginalYYAsyncSetFrame;

static void WCDHookYYAsyncLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalYYAsyncLayoutSubviews)(self, selector);
    WCDTryRenderBubble((UIView *)self);
}

// Just-sent voice bubbles flash green: setImage:/setContents: fire
// before bounds are final, so rendering waits for a later layout.
// Render as soon as the view lands in the window / gets its frame.
static void WCDHookYYAsyncDidMove(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalYYAsyncDidMove)(self, selector);
    if (((UIView *)self).window) WCDTryRenderBubble((UIView *)self);
}

static void WCDHookYYAsyncSetFrame(id self, SEL selector, CGRect frame) {
    ((void (*)(id, SEL, CGRect))WCDOriginalYYAsyncSetFrame)(self, selector, frame);
    if (((UIView *)self).window) WCDTryRenderBubble((UIView *)self);
}

// fix17 catch-all: the 1796637321 export proved the bubble bitmap always
// ends up in the view's layer.contents (171x120, default green/grey) even
// though setImage: never fired for it — so the image must arrive by a path
// that bypasses the property (async display writing contents directly).
// Hook CALayer.setContents: and only act when the layer belongs to a
// YYAsyncImageView: whatever loader produced the bitmap, it has to pass
// through this one call to appear on screen. The check is cheap (delegate
// class + contents size) so the global hook costs nothing on other layers.

static void WCDHookLayerSetContents(id self, SEL selector, id contents) {
    ((void (*)(id, SEL, id))WCDOriginalLayerSetContents)(self, selector, contents);
    CALayer *layer = (CALayer *)self;
    id delegate = layer.delegate;
    if (!delegate || ![delegate isKindOfClass:UIView.class]) return;
    static Class yyAsyncClass = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ yyAsyncClass = NSClassFromString(@"YYAsyncImageView"); });
    if (!yyAsyncClass || ![delegate isKindOfClass:yyAsyncClass]) return;
    if (!contents || CFGetTypeID((__bridge CFTypeRef)contents) != CGImageGetTypeID()) return;
    CGImageRef cg = (__bridge CGImageRef)contents;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    if (!(w == 171 || w == 173 || (w == 150 && h == 150))) return;
    CGFloat r, g, b;
    WCDAvgColorOfCGImage(cg, &r, &g, &b);
    BOOL sender = NO, kind = NO;
    if (r >= 0 && g > 120 && g > r + 40) { sender = YES; kind = YES; }
    else if (r >= 0 && fabs(r - g) < 25 && fabs(g - b) < 25) { sender = NO; kind = YES; }
    if (kind) {
        int cellKind = WCDCellBubbleKind((UIView *)delegate);
        if (cellKind) {
            BOOL forceDark = (cellKind == 2);
            if (forceDark) sender = WCDCellIsSender((UIView *)delegate);
            int sliceKind = (h == 120 || h == 150) ? 0 : (h <= 12) ? 2 : -1;
            sliceKind = WCDResolveSliceKind(sliceKind, (UIView *)delegate);
            // fix55: the original IMP above just reset this layer's
            // contents to WeChat's default bitmap. The render-key
            // early-return inside WCDSetBubbleImage would see a matching
            // key (same size/sender on a reused cell) and return without
            // replacing it — so reused cells silently reverted to the
            // default bubble (receiver tail at the bottom-left, file and
            // location cards back to default). Clear the stored key so
            // this path always re-renders our image.
            objc_setAssociatedObject((UIView *)delegate, &kWCDBubbleRenderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            // fix52: render a fresh standalone image and put it in as the
            // contents — the original bitmap is replaced outright, nothing
            // is overlaid on it and nothing is cleared to nil.
            WCDSetBubbleImage((UIView *)delegate, sender, forceDark, sliceKind, @"layer.setContents:");
        } else {
            // fix26: non-text bubble (voice/location/red-packet/...): leave
            // the original bitmap alone and drop any shape an earlier build
            // attached to this view.
            WCDRemoveBubbleImage((UIView *)delegate, @"layer.setContents:", NO);
        }
    }
}

// fix22: transparent backgrounds for the voice-to-text pill and the
// recall notice pill. Both pills are UIVisualEffectView (tag 102289) inside
// their cells — the recall pill in RevokeMessageCellView (covers both
// "你撤回了一条消息" and "XXX撤回了一条消息", same cell class), the 转文字
// pill in VoiceMessageCellView. The effect view is a sibling of the text,
// not its parent, so hiding it leaves the text visible with no background
// and the wallpaper shows through. The time pills (ChatTimeCellView) use
// the same effect view class but are a different cell — untouched. The
// 转文字 button also exists in a hidden 64-wide variant whose background is
// a 1x1 stretchable image or a solid color; clear those too so it stays
// transparent whenever it appears.
// fix28: hiding the effect view leaves the pill's outline. The frosted
// fill is the UIVisualEffectView, but the stroke is the pill container
// UIView's layer border — the dump shows no background color and no shape
// sublayer on the container, so the rim can only be its layer border.
// Clear the border on both the effect view and its container when the fill
// goes, or the pill keeps a visible rim against the wallpaper.
static void WCDHidePillEffectView(UIVisualEffectView *effect) {
    effect.hidden = YES;
    effect.layer.borderWidth = 0;
    UIView *container = effect.superview;
    if (container) container.layer.borderWidth = 0;
}

static void WCDHideEffectViewsInView(UIView *view) {
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UIVisualEffectView.class]) WCDHidePillEffectView((UIVisualEffectView *)sub);
        WCDHideEffectViewsInView(sub);
    }
}

static BOOL WCDContainsRichText(UIView *view) {
    for (UIView *sub in view.subviews) {
        if ([NSStringFromClass(sub.class) isEqualToString:@"CTRichTextView"]) return YES;
    }
    return NO;
}

static void WCDTransparentVoiceCell(UIView *view) {
    // Transcription container: plain UIView with dynamic bg color
    // holding CTRichTextView (debug 1797238459). Clear its bg.
    if (WCDContainsRichText(view)) {
        view.backgroundColor = UIColor.clearColor;
        view.layer.backgroundColor = UIColor.clearColor.CGColor;
    }
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UIVisualEffectView.class]) {
            WCDHidePillEffectView((UIVisualEffectView *)sub);
        } else if ([sub isKindOfClass:UIButton.class]) {
            UIButton *btn = (UIButton *)sub;
            btn.backgroundColor = [UIColor clearColor];
            for (UIView *bsub in btn.subviews) {
                if ([bsub isKindOfClass:UIImageView.class]) {
                    UIImageView *iv = (UIImageView *)bsub;
                    CGSize sz = iv.image.size;
                    if (sz.width <= 2 && sz.height <= 2) iv.hidden = YES;
                }
            }
        }
        WCDTransparentVoiceCell(sub);
    }
}

// fix24: "all small capsule backgrounds on the chat page transparent".
// The pills are all UIVisualEffectView (tag 102289) inside message cells,
// but the tag alone is not a safe discriminator: the same tag is on the
// multi-select toolbar backdrop (402x87, MMMultiSelectToolView) and the
// floating minimize button (22x72, MinimizeMultiTaskExpandableView), which
// must stay. So scope to ChatTableViewCell (the wrapper of every message
// cell) AND capsule size (height <= 32, width <= 350): that catches the
// recall pill, the system pill (transfer-expired etc.), the time pill, the
// 转文字 pill, the "重新编辑" pill, and any future small pill in any message
// cell — and nothing else. The per-class hooks above stay as a backstop.
static void WCDHideSmallEffectViewsInView(UIView *view) {
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UIVisualEffectView.class]) {
            CGSize sz = sub.bounds.size;
            if (sz.height <= 32 && sz.width <= 350) WCDHidePillEffectView((UIVisualEffectView *)sub);
        }
        WCDHideSmallEffectViewsInView(sub);
    }
}

// fix50: per-cell lookup cache. The bubble view, avatar, and bubble
// container are found once by walking the subtree, then cached on the
// cell. Every later layout validates the cached view with
// isDescendantOfView: (a short superview-chain walk) instead of
// re-walking the whole cell. A reused or rebuilt cell fails validation
// and re-walks once, then re-caches.
static UIView *WCDFindBubbleViewInCell(UIView *view) {
    for (UIView *sub in view.subviews) {
        if ([NSStringFromClass(sub.class) rangeOfString:@"YYAsyncImageView"].location != NSNotFound) {
            if (objc_getAssociatedObject(sub, &kWCDBubbleSliceKey)) return sub;
        }
        UIView *r = WCDFindBubbleViewInCell(sub);
        if (r) return r;
    }
    return nil;
}

static UIView *WCDCachedBubbleView(UIView *cell) {
    UIView *cached = objc_getAssociatedObject(cell, &kWCDBubbleViewKey);
    if (cached && [cached isDescendantOfView:cell]) return cached;
    UIView *found = WCDFindBubbleViewInCell(cell);
    if (found) objc_setAssociatedObject(cell, &kWCDBubbleViewKey, found, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return found;
}

static int WCDBubbleSliceKindInCell(UIView *view) {
    UIView *bubble = WCDCachedBubbleView(view);
    if (!bubble) return -1;
    NSNumber *s = objc_getAssociatedObject(bubble, &kWCDBubbleSliceKey);
    return s ? s.intValue : -1;
}

static UIView *WCDFindSenderAvatarInCell(UIView *view) {
    for (UIView *sub in view.subviews) {
        NSString *cn = NSStringFromClass(sub.class);
        if ([cn rangeOfString:@"HeadImage"].location != NSNotFound) {
            if (sub.frame.origin.x > 100) return sub;
            return nil; // receiver avatar found first: no sender avatar here.
        }
        UIView *r = WCDFindSenderAvatarInCell(sub);
        if (r) return r;
    }
    return nil;
}

static UIView *WCDCachedSenderAvatar(UIView *cell) {
    UIView *cached = objc_getAssociatedObject(cell, &kWCDAvatarViewKey);
    if (cached && [cached isDescendantOfView:cell]) return cached;
    UIView *found = WCDFindSenderAvatarInCell(cell);
    if (found) objc_setAssociatedObject(cell, &kWCDAvatarViewKey, found, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return found;
}

static UIView *WCDCachedBubbleContainer(UIView *cell, UIView *avatar) {
    UIView *cached = objc_getAssociatedObject(cell, &kWCDBubbleContainerKey);
    if (cached && [cached isDescendantOfView:cell]) return cached;
    UIView *parent = avatar.superview;
    if (!parent) return nil;
    for (UIView *sib in parent.subviews) {
        if (sib == avatar) continue;
        if (![sib isKindOfClass:UIView.class]) continue;
        for (UIView *g in sib.subviews) {
            if ([NSStringFromClass(g.class) rangeOfString:@"YYAsyncImageView"].location != NSNotFound) {
                objc_setAssociatedObject(cell, &kWCDBubbleContainerKey, sib, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                return sib;
            }
        }
    }
    return nil;
}

static BOOL WCDCellContainsClass(UIView *view, NSString *name) {
    if ([NSStringFromClass(view.class) isEqualToString:name]) return YES;
    for (UIView *sub in view.subviews) {
        if (WCDCellContainsClass(sub, name)) return YES;
    }
    return NO;
}

static UIView *WCDFindReceiverAvatarInCell(UIView *view) {
    for (UIView *sub in view.subviews) {
        if ([NSStringFromClass(sub.class) rangeOfString:@"HeadImage"].location != NSNotFound) {
            return sub.frame.origin.x <= 100 ? sub : nil;
        }
        UIView *r = WCDFindReceiverAvatarInCell(sub);
        if (r) return r;
    }
    return nil;
}

static void WCDMoveSenderAvatarToTail(UIView *view) {
    // Cell reuse: a cell that was sender (avatar moved to bottom) can be
    // reused for a receiver image; WeChat does not reset avatar y.
    UIView *receiver = WCDFindReceiverAvatarInCell(view);
    if (receiver) {
        if (receiver.frame.origin.y != 2.0) {
            receiver.frame = CGRectMake(receiver.frame.origin.x, 2.0,
                                        receiver.frame.size.width, receiver.frame.size.height);
        }
        return;
    }
    // Voice cells: transcription expands the container, avatar must
    // stay at the top like the receiver side.
    if (WCDCellContainsClass(view, @"VoiceMessageCellView")) {
        UIView *avatar = WCDCachedSenderAvatar(view);
        if (avatar && avatar.frame.origin.y != 2.0) {
            avatar.frame = CGRectMake(avatar.frame.origin.x, 2.0,
                                      avatar.frame.size.width, avatar.frame.size.height);
        }
        return;
    }
    int slice = WCDBubbleSliceKindInCell(view);
    if (slice < 0) {
        // fix53: a card (location/file) is always a single bubble, so its
        // avatar belongs at the bottom even before the bubble image has
        // arrived. Without this, a just-sent location message shows the
        // avatar at the top for ~2s until the image lands and the slice
        // is stored. Only do this for cards (cell kind 2) — a text
        // bubble's slice is genuinely unknown until the image arrives.
        UIView *avatar0 = WCDCachedSenderAvatar(view);
        if (!avatar0) return;
        if (WCDCellBubbleKind(avatar0) != 2) return;
        slice = 0;
    }
    BOOL isSlice = (slice != 0);
    UIView *avatar = WCDCachedSenderAvatar(view);
    if (!avatar) return;
    if (isSlice) {
        // Long message: tail is at the top (fix47), so the avatar
        // belongs at the top too. Set it explicitly — merely
        // returning would leave an earlier move in place.
        if (avatar.frame.origin.y != 2.0) {
            avatar.frame = CGRectMake(avatar.frame.origin.x, 2.0,
                                      avatar.frame.size.width, avatar.frame.size.height);
        }
        return;
    }
    UIView *parent = avatar.superview;
    if (!parent) return;
    UIView *container = WCDCachedBubbleContainer(view, avatar);
    CGFloat bubbleBottom = container ? CGRectGetMaxY(container.frame) : parent.bounds.size.height;
    CGFloat y = bubbleBottom - avatar.frame.size.height - 2.0;
    if (y > avatar.frame.origin.y) {
        avatar.frame = CGRectMake(avatar.frame.origin.x, y,
                                  avatar.frame.size.width, avatar.frame.size.height);
    }
}

static IMP WCDOriginalChatTableCellLayoutSubviews;
// fix55: keep the pressed/highlight variant hidden. File/location cells
// carry a second YYAsyncImageView (the pressed variant) that sits on top
// of the content view and holds WeChat's default bubble bitmap. fix53
// stopped rendering into it (so it no longer covers the filename/map),
// but when long-press makes it visible the bubble reverts to the default
// look. The main background view already carries our rendered bubble, so
// hiding the variant keeps our shape and the content visible. A variant
// is identified as a YYAsyncImageView beyond the first one in its parent
// that we never rendered into (no stored render key).
static void WCDHidePressedBubbleVariant(UIView *view) {
    for (UIView *sub in view.subviews) WCDHidePressedBubbleVariant(sub);
    UIView *first = nil;
    for (UIView *sub in view.subviews) {
        if ([NSStringFromClass(sub.class) rangeOfString:@"YYAsyncImageView"].location != NSNotFound) {
            if (!first) { first = sub; continue; }
            // A second YYAsyncImageView in the same container, with the
            // same frame as the background and no render of ours, is the
            // pressed variant — not a legitimate second bubble (an
            // attached image would have a different frame).
            if (!sub.hidden && CGRectEqualToRect(sub.frame, first.frame)) {
                NSNumber *rk = objc_getAssociatedObject(sub, &kWCDBubbleRenderKey);
                if (!rk) sub.hidden = YES;
            }
        }
    }
}

// fix61/fix62: transfer / red-packet cards. The debug dump (1797149095)
// shows red packet in WCPayC2CMessageCellView: container UIView 251x86
// holding a YYAsyncImageView background 256x86 (card bitmap + tail) and
// an inner card view 234.5x86 (WCPayWebImageView skin + overlay).
// fix61 clipped background + inner view: left corners rounded, but the
// card body's right edge sits inside the background frame (tail beyond
// it), so right corners stayed square, and transfer did not round at
// all (its cell class/structure may differ). fix62 masks the container
// itself with a rounded-rect-plus-tail path (true bubble silhouette,
// tail preserved) and also discovers any Pay cell view from the table
// cell layout, logging its class once so transfer identifies itself.
static IMP WCDOriginalPayCellLayout;
static const char kWCDPayCardStyledKey;
static const char kWCDPayCellViewKey;

static void WCDStylePayCardViews(UIView *view, int *budget) {
    if (!view || *budget <= 0) return;
    (*budget)--;
    CGSize size = view.bounds.size;
    if (size.width > 200 && size.height > 56) {
        NSString *name = NSStringFromClass(view.class);
        BOOL isBackground = [name rangeOfString:@"YYAsyncImageView"].location != NSNotFound;
        BOOL isInnerCard = NO;
        if (!isBackground) {
            for (UIView *sub in view.subviews) {
                if ([NSStringFromClass(sub.class) rangeOfString:@"WCPayWebImageView"].location != NSNotFound) {
                    isInnerCard = YES;
                    break;
                }
            }
        }
        if (isBackground || isInnerCard) {
            if (view.layer.cornerRadius != 18) view.layer.cornerRadius = 18;
            view.layer.cornerCurve = kCACornerCurveContinuous;
            view.clipsToBounds = YES;
        }
    }
    for (UIView *sub in view.subviews) WCDStylePayCardViews(sub, budget);
}

static UIView *WCDFindPayContainer(UIView *cellView) {
    UIView *best = nil;
    CGFloat bestArea = 0;
    for (UIView *sub in cellView.subviews) {
        CGSize size = sub.bounds.size;
        if (size.width <= 200 || size.height <= 56) continue;
        if ([NSStringFromClass(sub.class) rangeOfString:@"HeadImage"].location != NSNotFound) continue;
        CGFloat area = size.width * size.height;
        if (area > bestArea) { bestArea = area; best = sub; }
    }
    return best;
}

static BOOL WCDPayCellIsSender(UIView *cellView, UIView *container) {
    for (UIView *sub in cellView.subviews) {
        if ([NSStringFromClass(sub.class) rangeOfString:@"HeadImage"].location != NSNotFound) {
            return CGRectGetMidX(sub.frame) > cellView.bounds.size.width / 2;
        }
    }
    return CGRectGetMidX(container.frame) > cellView.bounds.size.width / 2;
}

static void WCDMaskPayContainer(UIView *container, BOOL sender) {
    CGRect bounds = container.bounds;
    if (bounds.size.width < 50 || bounds.size.height < 30) return;
    // fix65: mask with the exact message-bubble contour (same traced
    // silhouette text/file bubbles use), so card corners match message
    // corners precisely instead of a plain radius-18 rounded rect.
    CGPathRef bubblePath = WCDBubblePath(bounds, sender);
    CAShapeLayer *mask = nil;
    if ([container.layer.mask isKindOfClass:CAShapeLayer.class] &&
        [@"WCDPayCardMask" isEqualToString:container.layer.mask.name]) {
        mask = (CAShapeLayer *)container.layer.mask;
    } else {
        mask = [CAShapeLayer layer];
        mask.name = @"WCDPayCardMask";
        container.layer.mask = mask;
    }
    mask.frame = bounds;
    if (bubblePath) {
        mask.path = bubblePath;
        CGPathRelease(bubblePath);
    } else {
        mask.path = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:18].CGPath;
    }
}

static void WCDStylePayCell(UIView *cellView) {
    int budget = 200;
    WCDStylePayCardViews(cellView, &budget);
    UIView *container = WCDFindPayContainer(cellView);
    BOOL sender = container ? WCDPayCellIsSender(cellView, container) : YES;
    if (container) WCDMaskPayContainer(container, sender);
    if (!objc_getAssociatedObject(cellView, &kWCDPayCardStyledKey)) {
        objc_setAssociatedObject(cellView, &kWCDPayCardStyledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        WCDLogImageRequest([NSString stringWithFormat:@"CARD styled %@ container=%@ sender=%d",
            NSStringFromClass(cellView.class),
            container ? NSStringFromCGRect(container.frame) : @"none", sender]);
    }
}

static void WCDHookPayCellLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalPayCellLayout)(self, selector);
    WCDStylePayCell((UIView *)self);
}

static UIView *WCDFindPayCellView(UIView *view, int *budget) {
    if (!view || *budget <= 0) return nil;
    (*budget)--;
    NSString *name = NSStringFromClass(view.class);
    if ([name rangeOfString:@"Pay"].location != NSNotFound &&
        [name rangeOfString:@"CellView"].location != NSNotFound) {
        return view;
    }
    for (UIView *sub in view.subviews) {
        UIView *found = WCDFindPayCellView(sub, budget);
        if (found) return found;
    }
    return nil;
}

static void WCDHookChatTableCellLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalChatTableCellLayoutSubviews)(self, selector);
    UIView *cell = (UIView *)self;
    WCDHideSmallEffectViewsInView(cell);
    WCDHidePressedBubbleVariant(cell);
    WCDMoveSenderAvatarToTail(cell);
    UIView *payCell = objc_getAssociatedObject(cell, &kWCDPayCellViewKey);
    if (!payCell || ![payCell isDescendantOfView:cell]) {
        int budget = 80;
        payCell = WCDFindPayCellView(cell, &budget);
        if (payCell) {
            objc_setAssociatedObject(cell, &kWCDPayCellViewKey, payCell, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    if (payCell) WCDStylePayCell(payCell);
}

static IMP WCDOriginalRevokeLayoutSubviews;
static void WCDHookRevokeLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalRevokeLayoutSubviews)(self, selector);
    WCDHideEffectViewsInView((UIView *)self);
}

static IMP WCDOriginalTimeLayoutSubviews;
static void WCDHookTimeLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalTimeLayoutSubviews)(self, selector);
    WCDHideEffectViewsInView((UIView *)self);
}

static IMP WCDOriginalVoiceLayoutSubviews;
static void WCDHookVoiceLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalVoiceLayoutSubviews)(self, selector);
    WCDTransparentVoiceCell((UIView *)self);
}

// fix36: location map keeps a thin, even bezel-like gap from the bubble,
// like the iPhone 16 Pro screen-to-bezel distance (~8.4pt). Instead of a
// percentage scale (which leaves a wider gap on the sides than top/bottom,
// because the map is wider than tall), inset the map by a fixed 8pt on all
// four sides. The frame's aspect ratio changes slightly, so set the map and
// its backdrop to AspectFill + clipsToBounds to avoid stretching the map.
// The original frame is stored once and always used as the reference, so the
// size stays fixed and never compounds on repeated taps.
static const char kWCDMapOriginalFrameKey;

static void WCDShrinkLocationMap(UIView *cell) {
    for (UIView *container in cell.subviews) {
        if (![container isKindOfClass:UIView.class]) continue;
        UIView *mapView = nil;
        for (UIView *sub in container.subviews) {
            if ([NSStringFromClass(sub.class) isEqualToString:@"MMImageView"]) { mapView = sub; break; }
        }
        if (!mapView) continue;
        CGRect f = mapView.frame;
        CGFloat containerW = container.bounds.size.width;
        CGFloat containerH = container.bounds.size.height;
        if (containerW < 50 || containerH < 50) continue;
        NSValue *origVal = objc_getAssociatedObject(mapView, &kWCDMapOriginalFrameKey);
        CGRect orig;
        if (origVal) {
            orig = [origVal CGRectValue];
            if (f.size.width > orig.size.width + 1 || f.size.height > orig.size.height + 1) {
                orig = f;
                objc_setAssociatedObject(mapView, &kWCDMapOriginalFrameKey, [NSValue valueWithCGRect:orig], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } else if (f.size.width < containerW * 0.8) {
            CGFloat stripBottom = 51.3;
            for (UIView *sub in container.subviews) {
                if ([sub isKindOfClass:UIView.class] && sub.frame.size.height <= 1.0 &&
                    sub.frame.size.width > containerW * 0.9) {
                    stripBottom = CGRectGetMaxY(sub.frame);
                    break;
                }
            }
            orig = CGRectMake(0, stripBottom, containerW, containerH - stripBottom);
            objc_setAssociatedObject(mapView, &kWCDMapOriginalFrameKey, [NSValue valueWithCGRect:orig], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            orig = f;
            objc_setAssociatedObject(mapView, &kWCDMapOriginalFrameKey, [NSValue valueWithCGRect:orig], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        // fix43: the map's top must sit exactly on the divider line, no
        // hairline gap. Find the divider every time (thin view, height
        // <= 1pt, width > 90% of container) and use its bottom edge as the
        // map top, instead of trusting the stored original frame's y.
        CGFloat stripBottom = orig.origin.y;
        for (UIView *sub in container.subviews) {
            if ([sub isKindOfClass:UIView.class] && sub.frame.size.height <= 1.0 &&
                sub.frame.size.width > containerW * 0.9) {
                stripBottom = CGRectGetMaxY(sub.frame);
                break;
            }
        }
        // fix42: only the bottom two corners are rounded; the top two stay
        // square and flush against the divider line. Gap shrunk from 8pt to
        // 4pt. Bottom corner radius stays concentric with the bubble:
        // 18pt bubble corner minus 4pt inset = 14pt.
        CGFloat inset = 4.0;
        CGRect nf = CGRectMake(orig.origin.x + inset, stripBottom,
                               orig.size.width - 2 * inset, (orig.origin.y + orig.size.height - inset) - stripBottom);
        for (UIView *sub in container.subviews) {
            BOOL isMap = (sub == mapView);
            BOOL isBackdrop = [sub isKindOfClass:UIImageView.class] &&
                              (CGRectEqualToRect(sub.frame, f) || CGRectEqualToRect(sub.frame, orig));
            if (isMap || isBackdrop) {
                sub.frame = nf;
                sub.contentMode = UIViewContentModeScaleAspectFill;
                sub.clipsToBounds = YES;
                sub.layer.cornerRadius = 18.0 - inset;
                sub.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
                sub.layer.masksToBounds = YES;
            }
        }
    }
}

static IMP WCDOriginalLocationCellLayoutSubviews;
static void WCDHookLocationCellLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalLocationCellLayoutSubviews)(self, selector);
    WCDShrinkLocationMap((UIView *)self);
}

// Transcription text background must stay transparent always:
// toggling 转文字 off/on re-adds the effect view without a cell
// layout, so catch it at the effect view itself.
static BOOL WCDIsPillEffectView(UIView *view) {
    if (view.tag != 102289) return NO;
    for (UIView *v = view.superview; v; v = v.superview) {
        NSString *name = NSStringFromClass(v.class);
        if ([name isEqualToString:@"VoiceMessageCellView"] ||
            [name isEqualToString:@"ChatTableViewCell"]) return YES;
    }
    return NO;
}

static IMP WCDOriginalEffectDidMove;
static void WCDHookEffectDidMove(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalEffectDidMove)(self, selector);
    UIView *view = (UIView *)self;
    if (view.window && WCDIsPillEffectView(view)) {
        WCDHidePillEffectView((UIVisualEffectView *)view);
    }
}

static IMP WCDOriginalEffectSetHidden;
static void WCDHookEffectSetHidden(id self, SEL selector, BOOL hidden) {
    UIView *view = (UIView *)self;
    if (!hidden && WCDIsPillEffectView(view)) hidden = YES;
    ((void (*)(id, SEL, BOOL))WCDOriginalEffectSetHidden)(self, selector, hidden);
}

static IMP WCDOriginalViewSetBackgroundColor;
static void WCDHookViewSetBackgroundColor(id self, SEL selector, id color) {
    UIView *view = (UIView *)self;
    // Voice recording overlay bubble: WeChat green -> bubble blue.
    if (color && [color isKindOfClass:UIColor.class]) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if ([(UIColor *)color getRed:&r green:&g blue:&b alpha:&a] &&
            g > 0.55 && r < 0.35 && b < 0.5 &&
            ((view.bounds.size.width >= 120 && view.bounds.size.width <= 220 &&
              view.bounds.size.height >= 60 && view.bounds.size.height <= 110) ||
             (view.bounds.size.width >= 8 && view.bounds.size.width <= 24 &&
              view.bounds.size.height >= 4 && view.bounds.size.height <= 12))) {
            color = [UIColor colorWithRed:0 green:145 / 255.0 blue:1.0 alpha:a];
        }
    }
    if (color && [color isKindOfClass:UIColor.class] &&
        view.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark &&
        view.bounds.size.width >= 300 &&
        view.bounds.size.height >= 50 && view.bounds.size.height <= 90) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if ([(UIColor *)color getRed:&r green:&g blue:&b alpha:&a] &&
            fabs(r - 0.18) < 0.01 && fabs(g - 0.18) < 0.01) {
            color = [UIColor colorWithRed:0.85 green:0.96 blue:0.86 alpha:1.0];
        }
    }
    // Session-list selection bar: wide cell-sized green -> dark grey.
    if (color && [color isKindOfClass:UIColor.class] &&
        view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark &&
        view.bounds.size.width >= 300 &&
        view.bounds.size.height >= 50 && view.bounds.size.height <= 90) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        UIColor *resolved = [(UIColor *)color resolvedColorWithTraitCollection:view.traitCollection];
        if ([resolved getRed:&r green:&g blue:&b alpha:&a] && g > r + 0.04 && g > b) {
            color = [UIColor colorWithRed:0.18 green:0.18 blue:0.19 alpha:0.9];
        }
    }
    if (color && WCDContainsRichText(view)) {
        for (UIView *v = view.superview; v; v = v.superview) {
            if ([NSStringFromClass(v.class) isEqualToString:@"VoiceMessageCellView"]) {
                color = UIColor.clearColor;
                break;
            }
        }
    }
    ((void (*)(id, SEL, id))WCDOriginalViewSetBackgroundColor)(self, selector, color);
}

// Pin avatar corner radius: WeChat relayout resets it, 黄白助手
// re-applies its round-avatar radius a beat later, so the corners
// visibly flicker. Remember the largest radius ever set on an
// avatar layer and force it back whenever a smaller one arrives.
static const char kWCDAvatarRadiusKey;
static IMP WCDOriginalLayerSetCornerRadius;
static void WCDHookLayerSetCornerRadius(id self, SEL selector, CGFloat radius) {
    CALayer *layer = (CALayer *)self;
    id delegate = layer.delegate;
    BOOL isAvatar = NO;
    if ([delegate isKindOfClass:UIView.class]) {
        UIView *view = (UIView *)delegate;
        if ([NSStringFromClass(view.class) rangeOfString:@"HeadImage"].location != NSNotFound) {
            isAvatar = YES;
        } else if ([NSStringFromClass(view.superview.class) rangeOfString:@"HeadImage"].location != NSNotFound) {
            isAvatar = YES;
        }
    }
    if (isAvatar) {
        NSNumber *stored = objc_getAssociatedObject(layer, &kWCDAvatarRadiusKey);
        if (!stored || radius > stored.doubleValue) {
            objc_setAssociatedObject(layer, &kWCDAvatarRadiusKey, @(radius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (radius < stored.doubleValue) {
            radius = stored.doubleValue;
        }
    }
    ((void (*)(id, SEL, CGFloat))WCDOriginalLayerSetCornerRadius)(self, selector, radius);
}

// Recording bubble tail is a shape layer filled WeChat green.
static IMP WCDOriginalShapeSetFillColor;
static void WCDHookShapeSetFillColor(id self, SEL selector, CGColorRef color) {
    if (color) {
        const CGFloat *c = CGColorGetComponents(color);
        size_t n = CGColorGetNumberOfComponents(color);
        if (n >= 3 && c[1] > 0.55 && c[0] < 0.35 && c[2] < 0.5) {
            CAShapeLayer *layer = (CAShapeLayer *)self;
            if (layer.bounds.size.width >= 8 && layer.bounds.size.width <= 24 &&
                layer.bounds.size.height >= 4 && layer.bounds.size.height <= 12) {
                color = [UIColor colorWithRed:0 green:145 / 255.0 blue:1.0 alpha:(n >= 4 ? c[3] : 1.0)].CGColor;
            }
        }
    }
    ((void (*)(id, SEL, CGColorRef))WCDOriginalShapeSetFillColor)(self, selector, color);
}

// Recording overlay bubble is a green bitmap (tail included);
// recolor the whole bitmap blue, preserving alpha.
static UIImage *WCDBlueTintedIfGreen(UIImage *image) {
    if (!image || !image.CGImage) return image;
    BOOL big = image.size.width >= 120 && image.size.width <= 220 &&
               image.size.height >= 60 && image.size.height <= 110;
    BOOL tail = image.size.width >= 8 && image.size.width <= 24 &&
                image.size.height >= 4 && image.size.height <= 12;
    if (!big && !tail) return image;
    CGFloat r, g, b;
    WCDAvgColorOfImage(image, &r, &g, &b);
    if (!(g > 120 && r < 90 && b < 130)) return image;
    UIGraphicsBeginImageContextWithOptions(image.size, NO, image.scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGRect rect = CGRectMake(0, 0, image.size.width, image.size.height);
    CGContextTranslateCTM(ctx, 0, image.size.height);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextClipToMask(ctx, rect, image.CGImage);
    CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:0 green:145 / 255.0 blue:1.0 alpha:1.0].CGColor);
    CGContextFillRect(ctx, rect);
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out ?: image;
}

static IMP WCDOriginalImageViewSetImage;
static void WCDHookImageViewSetImage(id self, SEL selector, UIImage *image) {
    image = WCDBlueTintedIfGreen(image);
    ((void (*)(id, SEL, id))WCDOriginalImageViewSetImage)(self, selector, image);
}

// Tab bar: hide labels, center icons.
static void WCDCenterTabIcons(UIView *view) {
    for (UIView *sub in view.subviews) {
        if ([sub isKindOfClass:UILabel.class]) sub.hidden = YES;
        if ([NSStringFromClass(sub.class) isEqualToString:@"MMWebImageView"]) {
            CGRect f = sub.frame;
            f.origin.y = (54.0 - f.size.height) / 2.0;
            sub.frame = f;
        }
        WCDCenterTabIcons(sub);
    }
}

static IMP WCDOriginalTabItemLayout;
static void WCDHookTabItemLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalTabItemLayout)(self, selector);
    WCDCenterTabIcons((UIView *)self);
}

// Session list hover: dark grey instead of green, dark mode only;
// light mode keeps WeChat's original green.
static IMP WCDOriginalCursorInit;
static id WCDHookCursorInit(id self, SEL selector, int type, float height, UIColor *color) {
    return ((id (*)(id, SEL, int, float, UIColor *))WCDOriginalCursorInit)(
        self, selector, type, height,
        [UIColor colorWithRed:0 green:87 / 255.0 blue:217 / 255.0 alpha:1.0]);
}
static IMP WCDOriginalSetCursorColor;
static void WCDHookSetCursorColor(id self, SEL selector, UIColor *color) {
    ((void (*)(id, SEL, UIColor *))WCDOriginalSetCursorColor)(
        self, selector,
        [UIColor colorWithRed:0 green:87 / 255.0 blue:217 / 255.0 alpha:1.0]);
    [(UIView *)self setNeedsDisplay];
}

static IMP WCDOriginalCoverSetCursorColor;
static void WCDHookCoverSetCursorColor(id self, SEL selector, UIColor *color) {
    ((void (*)(id, SEL, UIColor *))WCDOriginalCoverSetCursorColor)(
        self, selector,
        [UIColor colorWithRed:0 green:87 / 255.0 blue:217 / 255.0 alpha:1.0]);
}

// Appearance switch without restart: cached bubble images are keyed by
// dark/light, but visible cells never re-render until layout. On trait
// change, force relayout of chat cells so they pick the new appearance.
static void WCDInvalidateAppearance(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    if ([name isEqualToString:@"ChatTableViewCell"] ||
        [name isEqualToString:@"NewMainFrameCell"]) {
        [view setNeedsLayout];
        [view layoutIfNeeded];
    }
    for (UIView *sub in view.subviews) WCDInvalidateAppearance(sub);
}
static IMP WCDOriginalWindowTraitChange;
static void WCDHookWindowTraitChange(id self, SEL selector, UITraitCollection *previous) {
    ((void (*)(id, SEL, UITraitCollection *))WCDOriginalWindowTraitChange)(self, selector, previous);
    if (previous.userInterfaceStyle != [(UIView *)self traitCollection].userInterfaceStyle) {
        dispatch_async(dispatch_get_main_queue(), ^{
            WCDInvalidateAppearance((UIView *)self);
        });
    }
}

static unsigned WCDInstallTransparentPillHooks(void) {
    unsigned installed = 0;
    Class tableCell = NSClassFromString(@"ChatTableViewCell");
    if (tableCell) {
        installed += WCDInstallMethod(tableCell, @selector(layoutSubviews),
                                      (IMP)WCDHookChatTableCellLayoutSubviews, &WCDOriginalChatTableCellLayoutSubviews,
                                      @encode(void), 2, NULL);
    }
    Class revoke = NSClassFromString(@"RevokeMessageCellView");
    if (revoke) {
        installed += WCDInstallMethod(revoke, @selector(layoutSubviews),
                                      (IMP)WCDHookRevokeLayoutSubviews, &WCDOriginalRevokeLayoutSubviews,
                                      @encode(void), 2, NULL);
    }
    Class time = NSClassFromString(@"ChatTimeCellView");
    if (time) {
        installed += WCDInstallMethod(time, @selector(layoutSubviews),
                                      (IMP)WCDHookTimeLayoutSubviews, &WCDOriginalTimeLayoutSubviews,
                                      @encode(void), 2, NULL);
    }
    Class voice = NSClassFromString(@"VoiceMessageCellView");
    if (voice) {
        installed += WCDInstallMethod(voice, @selector(layoutSubviews),
                                      (IMP)WCDHookVoiceLayoutSubviews, &WCDOriginalVoiceLayoutSubviews,
                                      @encode(void), 2, NULL);
    }
    installed += WCDInstallMethod(UIImageView.class, @selector(setImage:),
                                  (IMP)WCDHookImageViewSetImage, &WCDOriginalImageViewSetImage,
                                  @encode(void), 3, @encode(id));
    installed += WCDInstallMethod(CAShapeLayer.class, @selector(setFillColor:),
                                  (IMP)WCDHookShapeSetFillColor, &WCDOriginalShapeSetFillColor,
                                  @encode(void), 3, @encode(CGColorRef));
    installed += WCDInstallMethod(CALayer.class, @selector(setCornerRadius:),
                                  (IMP)WCDHookLayerSetCornerRadius, &WCDOriginalLayerSetCornerRadius,
                                  @encode(void), 3, @encode(CGFloat));
    installed += WCDInstallMethod(UIView.class, @selector(setBackgroundColor:),
                                  (IMP)WCDHookViewSetBackgroundColor, &WCDOriginalViewSetBackgroundColor,
                                  @encode(void), 3, @encode(id));
    installed += WCDInstallMethod(UIVisualEffectView.class, @selector(didMoveToWindow),
                                  (IMP)WCDHookEffectDidMove, &WCDOriginalEffectDidMove,
                                  @encode(void), 2, NULL);
    installed += WCDInstallMethod(UIVisualEffectView.class, @selector(setHidden:),
                                  (IMP)WCDHookEffectSetHidden, &WCDOriginalEffectSetHidden,
                                  @encode(void), 3, @encode(BOOL));
    Class cursor = NSClassFromString(@"MMCursorView");
    if (cursor) {
        installed += WCDInstallMethod(cursor, NSSelectorFromString(@"initWithCursorType:andHeight:andCursorColor:"),
                                      (IMP)WCDHookCursorInit, &WCDOriginalCursorInit,
                                      @encode(id), 5, NULL);
        installed += WCDInstallMethod(cursor, NSSelectorFromString(@"setCursorColor:"),
                                      (IMP)WCDHookSetCursorColor, &WCDOriginalSetCursorColor,
                                      @encode(void), 3, @encode(id));
    }
    Class cover = NSClassFromString(@"MMRichTextCoverView");
    if (cover) {
        installed += WCDInstallMethod(cover, NSSelectorFromString(@"setCursorColor:"),
                                      (IMP)WCDHookCoverSetCursorColor, &WCDOriginalCoverSetCursorColor,
                                      @encode(void), 3, @encode(id));
    }
    installed += WCDInstallMethod(UIWindow.class, @selector(traitCollectionDidChange:),
                                  (IMP)WCDHookWindowTraitChange, &WCDOriginalWindowTraitChange,
                                  @encode(void), 3, @encode(id));
    Class tabItem = NSClassFromString(@"WCLiquidGlassTabBarItemContentView");
    if (tabItem) {
        installed += WCDInstallMethod(tabItem, @selector(layoutSubviews),
                                      (IMP)WCDHookTabItemLayout, &WCDOriginalTabItemLayout,
                                      @encode(void), 2, NULL);
    }
    Class location = NSClassFromString(@"LocationMessageCellView");
    if (location) {
        installed += WCDInstallMethod(location, @selector(layoutSubviews),
                                      (IMP)WCDHookLocationCellLayoutSubviews, &WCDOriginalLocationCellLayoutSubviews,
                                      @encode(void), 2, NULL);
    }
    return installed;
}

static unsigned WCDInstallBubbleHooks(void) {
    unsigned installed = 0;
    unsigned contentsHook = 0;
    Class yyAsync = NSClassFromString(@"YYAsyncImageView");
    if (yyAsync) {
        installed += WCDInstallMethod(yyAsync, @selector(setImage:),
                                      (IMP)WCDHookYYAsyncSetImage, &WCDOriginalYYAsyncSetImage,
                                      @encode(void), 3, @encode(id));
        installed += WCDInstallMethod(yyAsync, @selector(layoutSubviews),
                                      (IMP)WCDHookYYAsyncLayoutSubviews, &WCDOriginalYYAsyncLayoutSubviews,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(yyAsync, @selector(didMoveToWindow),
                                      (IMP)WCDHookYYAsyncDidMove, &WCDOriginalYYAsyncDidMove,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(yyAsync, @selector(setFrame:),
                                      (IMP)WCDHookYYAsyncSetFrame, &WCDOriginalYYAsyncSetFrame,
                                      @encode(void), 3, @encode(CGRect));
        installed += WCDInstallMethod(yyAsync, sel_registerName("traitCollectionDidChange:"),
                                      (IMP)WCDHookYYAsyncTraitChanged, &WCDOriginalYYAsyncTraitChanged,
                                      @encode(void), 3, @encode(id));
    }
    contentsHook = WCDInstallMethod(CALayer.class, @selector(setContents:),
                                    (IMP)WCDHookLayerSetContents, &WCDOriginalLayerSetContents,
                                    @encode(void), 3, @encode(id));
    unsigned pillHooks = WCDInstallTransparentPillHooks();
    // BOOT line: proves this exact build is loaded and which hooks installed.
    // If the next export's imagelog has no BOOT line, the dylib on the phone
    // is not this build. If it has BOOT but no ATTACH, the hooks are in place
    // and the bubble genuinely never passes any of them. Log once: repeat
    // installs report 0 because the originals are already saved.
    static BOOL bootLogged = NO;
    if (!bootLogged) {
        bootLogged = YES;
        WCDLogImageRequest([NSString stringWithFormat:@"BOOT 1.3.0 yyAsync=%@ setImage/layout/trait=%u contents=%u pills=%u",
            yyAsync ? @"yes" : @"NO", installed, contentsHook, pillHooks]);
    }
    return installed + contentsHook + pillHooks;
}

static BOOL WCDHookUsesContactListSearchBarStyle(id self, SEL selector) {
    if (WCDOriginalUsesContactListSearchBarStyle &&
        ((BOOL (*)(id, SEL))WCDOriginalUsesContactListSearchBarStyle)(self, selector)) {
        return YES;
    }
    SEL sbSel = sel_registerName("searchBar");
    if ([self respondsToSelector:sbSel]) {
        id sb = ((id (*)(id, SEL))objc_msgSend)(self, sbSel);
        if (sb) {
            SEL voiceSel = sel_registerName("voiceEntryStyle");
            if ([sb respondsToSelector:voiceSel]) {
                NSInteger voiceStyle = ((NSInteger (*)(id, SEL))objc_msgSend)(sb, voiceSel);
                if (voiceStyle != 0) return NO;
            }
        }
    }
    return YES;
}

#pragma mark - Navigation Bar Soft-Edge Fix (iOS < 26)

static void WCDDisableBrokenBackdrop(UIView *view) {
    if (!view || !WCDBackdropLayerSelector || ![view respondsToSelector:WCDBackdropLayerSelector]) return;
    id layerObj = ((id (*)(id, SEL))objc_msgSend)(view, WCDBackdropLayerSelector);
    if (![layerObj isKindOfClass:CALayer.class]) return;
    CALayer *backdrop = (CALayer *)layerObj;
    if (!backdrop.hidden) backdrop.hidden = YES;
    if (backdrop.opacity != 0.0f) backdrop.opacity = 0.0f;
    if (backdrop.filters.count > 0) backdrop.filters = nil;
}

static id WCDHookSoftEdgeInitWithFrame(id self, SEL selector, CGRect frame) {
    id instance = ((id (*)(id, SEL, CGRect))WCDOriginalSoftEdgeInit)(self, selector, frame);
    if (instance) WCDDisableBrokenBackdrop(instance);
    return instance;
}

static void WCDHookSoftEdgeLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalSoftEdgeLayout)(self, selector);
    WCDDisableBrokenBackdrop(self);
}

static void WCDHookSoftEdgeRefreshBlur(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalSoftEdgeRefresh)(self, selector);
    WCDDisableBrokenBackdrop(self);
}

#pragma mark - Article Bottom Glass Fix (iOS < 26)

static void WCDHideBizGlassView(UIView *view) {
    if (!view) return;
    if (!view.hidden) view.hidden = YES;
    if (view.alpha != 0.0) view.alpha = 0.0;
    if (WCDBizGlassEffectViewSelector && [view respondsToSelector:WCDBizGlassEffectViewSelector]) {
        id ev = ((id (*)(id, SEL))objc_msgSend)(view, WCDBizGlassEffectViewSelector);
        if ([ev isKindOfClass:UIView.class]) {
            UIView *effectView = (UIView *)ev;
            if (!effectView.hidden) effectView.hidden = YES;
            if (effectView.alpha != 0.0) effectView.alpha = 0.0;
        }
    }
}

static id WCDHookBizGlassInit(id self, SEL selector) {
    id instance = ((id (*)(id, SEL))WCDOriginalBizGlassInit)(self, selector);
    if (instance) WCDHideBizGlassView(instance);
    return instance;
}

static void WCDHookBizGlassLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalBizGlassLayout)(self, selector);
    WCDHideBizGlassView(self);
}

static void WCDHookBizGlassSetFrame(id self, SEL selector, CGRect frame) {
    ((void (*)(id, SEL, CGRect))WCDOriginalBizGlassSetFrame)(self, selector, frame);
    WCDHideBizGlassView(self);
}

#pragma mark - Glass Containers & Navigation Bar Items

static void WCDEnhanceFallbackContainer(UIView *container) {
    if (!container || !WCDContentViewsSelector || ![container respondsToSelector:WCDContentViewsSelector]) return;
    id viewsObj = ((id (*)(id, SEL))objc_msgSend)(container, WCDContentViewsSelector);
    if (![viewsObj isKindOfClass:NSArray.class]) return;
    for (id item in (NSArray *)viewsObj) {
        if (![item isKindOfClass:UIView.class]) continue;
        UIView *itemView = (UIView *)item;
        CGRect bounds = itemView.bounds;
        if (itemView.hidden || itemView.alpha < 0.01 || bounds.size.width < 28.0 || bounds.size.height < 28.0) continue;
        itemView.clipsToBounds = NO;
        CGFloat radius = itemView.layer.cornerRadius > 0.0
            ? itemView.layer.cornerRadius
            : MIN(bounds.size.width, bounds.size.height) * 0.5;
        WCDAttachFauxGlass(itemView, bounds, radius);
    }
}

static void WCDAdjustThirdPartyInputButtons(UIView *inputBar);

static void WCDHookFallbackLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalFallbackLayout)(self, selector);
    WCDEnhanceFallbackContainer(self);
    UIView *sv = [(UIView *)self superview];
    if (sv && WCDInputToolViewBarClass && [sv isKindOfClass:WCDInputToolViewBarClass]) {
        WCDAdjustThirdPartyInputButtons(sv);
    }
}

static UIView *WCDHookGlassEffectFactory(id self, SEL selector, UIView *contentView,
                                         NSUInteger style, CGFloat cornerRadius,
                                         UIColor *tintColor, BOOL interactive) {
    UIView *result = ((UIView *(*)(id, SEL, UIView *, NSUInteger, CGFloat, UIColor *, BOOL))WCDOriginalGlassFactory)(
        self, selector, contentView, style, cornerRadius, tintColor, interactive);
    if (WCDMountingSearchNavGlass && (!result || result == contentView) && contentView) {
        // The stock attachment discards the result if the old OS factory returns its input.
        result = [[UIView alloc] initWithFrame:contentView.bounds];
        contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [result addSubview:contentView];
    }
    if (contentView) {
        NSString *cCls = NSStringFromClass(contentView.class);
        if ([cCls containsString:@"TitleView"] || [cCls containsString:@"BadgeView"]) {
            return result;
        }
    }
    if ([result isKindOfClass:UIView.class] && !WCDContainsVisualEffectView(result, 0)) {
        CGRect b = result.bounds;
        WCDFauxGlassView *glass = [[WCDFauxGlassView alloc] initWithFrame:b];
        glass.glassCornerRadius = cornerRadius;
        glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [result insertSubview:glass atIndex:0];
    }
    return result;
}

static BOOL WCDIsInsideNavigationButtonBar(UIView *view) {
    NSString *selfCls = NSStringFromClass(view.class);
    if ([selfCls containsString:@"TitleView"]) return NO;
    BOOL inButtonBar = NO;
    BOOL inNavBar = NO;
    UIView *cur = view.superview;
    int depth = 0;
    while (cur && depth < 6) {
        NSString *cls = NSStringFromClass(cur.class);
        if ([cls containsString:@"TitleControl"] || [cls containsString:@"TitleView"]) return NO;
        if ([cls isEqualToString:@"_UIButtonBarStackView"]) inButtonBar = YES;
        if ([cur isKindOfClass:UINavigationBar.class]) {
            inNavBar = YES;
            break;
        }
        cur = cur.superview;
        depth++;
    }
    return inNavBar && inButtonBar;
}

static BOOL WCDNavItemHasTextTitle(UIView *view) {
    SEL btnSel = sel_registerName("barButton");
    if ([view respondsToSelector:btnSel]) {
        id btn = ((id (*)(id, SEL))objc_msgSend)(view, btnSel);
        if ([btn isKindOfClass:UIButton.class]) {
            NSString *title = [(UIButton *)btn titleForState:UIControlStateNormal];
            if (title.length > 0) return YES;
        }
    }
    return NO;
}

static CGSize WCDPadNavButtonSize(UIView *view, CGSize orig) {
    if (!WCDIsInsideNavigationButtonBar(view)) return orig;
    NSString *cls = NSStringFromClass(view.class);
    if ([cls containsString:@"TitleView"]) return orig;
    if (orig.width < 8.0 || orig.height < 12.0 || orig.width > 120.0) return orig;
    if (!WCDNavItemHasTextTitle(view) && orig.width <= 48.0) {
        return CGSizeMake(36.0, 36.0);
    }
    CGFloat w = MAX(36.0, orig.width + 12.0);
    return CGSizeMake(w, 36.0);
}

static CGSize WCDHookBarItemIntrinsicContentSize(id self, SEL selector) {
    CGSize orig = ((CGSize (*)(id, SEL))WCDOriginalBarItemIntrinsicSize)(self, selector);
    return WCDPadNavButtonSize(self, orig);
}

static CGSize WCDHookBarItemSizeThatFits(id self, SEL selector, CGSize size) {
    CGSize orig = ((CGSize (*)(id, SEL, CGSize))WCDOriginalBarItemSizeThatFits)(self, selector, size);
    return WCDPadNavButtonSize(self, orig);
}

static void WCDEnhanceBarItemView(UIView *barItem) {
    if (!barItem) return;
    if (barItem.hidden || !WCDIsInsideNavigationButtonBar(barItem)) {
        UIView *oldGlass = [barItem viewWithTag:WCDFauxGlassTag];
        if ([oldGlass isKindOfClass:WCDFauxGlassView.class]) {
            [oldGlass removeFromSuperview];
        }
        return;
    }
    CGRect bounds = barItem.bounds;
    if (bounds.size.width < 8.0 || bounds.size.height < 12.0 || bounds.size.width > 140.0) return;

    barItem.clipsToBounds = NO;

    // Keep glass within bounds so highlight and swipe-back animations stay unclipped.
    if (bounds.size.width >= 35.0 && bounds.size.height >= 35.0) {
        WCDAttachFauxGlass(barItem, bounds, MIN(bounds.size.width, bounds.size.height) * 0.5);
        for (UIView *sub in barItem.subviews) {
            if (sub.tag == WCDFauxGlassTag || sub.hidden) continue;
            NSString *sCls = NSStringFromClass(sub.class);
            if ([sCls containsString:@"Badge"] || [sCls containsString:@"RedDot"]) continue;
            CGRect sf = sub.frame;
            if (sf.size.width < 14.0 && sf.size.height < 14.0) continue; // Skip corner indicators
            if (sf.size.width > 0 && sf.size.height > 0 &&
                (sf.size.width < bounds.size.width - 1.0 || sf.size.height < bounds.size.height - 1.0)) {
                sf.origin.x = floor((bounds.size.width - sf.size.width) * 0.5);
                sf.origin.y = floor((bounds.size.height - sf.size.height) * 0.5);
                if (!CGRectEqualToRect(sub.frame, sf)) sub.frame = sf;
            }
        }
    } else {
        CGFloat pillH = 36.0;
        CGFloat pillW = (bounds.size.width <= 28.0) ? 36.0 : (bounds.size.width + 16.0);
        CGRect pillFrame = CGRectMake(floor((bounds.size.width - pillW) * 0.5),
                                      floor((bounds.size.height - pillH) * 0.5),
                                      pillW, pillH);
        WCDAttachFauxGlass(barItem, pillFrame, pillH * 0.5);
    }
}

static void WCDHookBarItemLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalBarItemLayout)(self, selector);
    WCDEnhanceBarItemView(self);
}

static void WCDHookBarItemDidMoveToSuperview(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalBarItemDidMove)(self, selector);
    WCDEnhanceBarItemView(self);
}

static void WCDHookRightTopMenuLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalRightTopMenuLayout)(self, selector);
    WCDEnhanceBarItemView(self);
}

static void WCDHookRightTopMenuDidMove(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalRightTopMenuDidMove)(self, selector);
    WCDEnhanceBarItemView(self);
}

#pragma mark - Floating Glass Tab Bar (iOS < 26)

static void WCDEnhanceTabBar(UITabBar *tabBar) {
    if (![tabBar isKindOfClass:UITabBar.class] || tabBar.hidden) return;
    CGRect bounds = tabBar.bounds;
    if (bounds.size.width < 200.0 || bounds.size.height < 48.0) return;

    for (UIView *sub in tabBar.subviews) {
        NSString *cls = NSStringFromClass(sub.class);
        if ([cls isEqualToString:@"_UIBarBackground"] ||
            (sub.class == UIView.class && sub.tag != WCDFauxGlassTag &&
             fabs(sub.frame.size.width - bounds.size.width) < 2.0 &&
             fabs(sub.frame.size.height - bounds.size.height) < 2.0)) {
            if (!sub.hidden) sub.hidden = YES;
        }
    }

    tabBar.clipsToBounds = NO;
    CGFloat insetX = 16.0;
    CGFloat pillH = 56.0;
    CGFloat pillY = -2.0;
    CGRect pillFrame = CGRectMake(insetX, pillY, bounds.size.width - insetX * 2.0, pillH);
    WCDFauxGlassView *glass = WCDAttachFauxGlass(tabBar, pillFrame, pillH * 0.5);
    if (!glass) return;

    NSArray<UITabBarItem *> *items = tabBar.items;
    NSUInteger count = items.count;
    CGFloat pad = 4.0;
    if (count > 0) {
        CGFloat innerX = insetX + pad;
        CGFloat slotW = (pillFrame.size.width - pad * 2.0) / (CGFloat)count;

        NSMutableArray<UIView *> *customItems = [NSMutableArray array];
        NSMutableArray<UIView *> *sysButtons = [NSMutableArray array];
        for (UIView *sub in tabBar.subviews) {
            if (sub.hidden) continue;
            NSString *cls = NSStringFromClass(sub.class);
            if ([cls isEqualToString:@"MMTabBarItemView"]) {
                [customItems addObject:sub];
            } else if ([cls isEqualToString:@"UITabBarButton"]) {
                [sysButtons addObject:sub];
            }
        }
        NSComparator byX = ^NSComparisonResult(UIView *a, UIView *b) {
            if (a.frame.origin.x < b.frame.origin.x) return NSOrderedAscending;
            if (a.frame.origin.x > b.frame.origin.x) return NSOrderedDescending;
            return NSOrderedSame;
        };
        [customItems sortUsingComparator:byX];
        [sysButtons sortUsingComparator:byX];

        for (NSUInteger idx = 0; idx < customItems.count && idx < count; idx++) {
            UIView *itemView = customItems[idx];
            CGRect f = CGRectMake(innerX + slotW * (CGFloat)idx, 0.0, slotW, bounds.size.height);
            if (!CGRectEqualToRect(itemView.frame, f)) {
                itemView.frame = f;
            }
            for (UIView *child in itemView.subviews) {
                NSString *cCls = NSStringFromClass(child.class);
                if ([child isKindOfClass:UILabel.class]) {
                    CGRect lf = child.frame;
                    lf.origin.x = 0.0;
                    lf.size.width = slotW;
                    if (!CGRectEqualToRect(child.frame, lf)) child.frame = lf;
                } else if ([cCls containsString:@"ImageView"] && ![cCls containsString:@"Badge"]) {
                    CGRect imf = child.frame;
                    imf.origin.x = floor((slotW - imf.size.width) * 0.5);
                    if (!CGRectEqualToRect(child.frame, imf)) child.frame = imf;
                }
            }
        }
        for (NSUInteger idx = 0; idx < sysButtons.count && idx < count; idx++) {
            UIView *btn = sysButtons[idx];
            CGRect f = CGRectMake(innerX + slotW * (CGFloat)idx, 0.0, slotW, bounds.size.height);
            if (!CGRectEqualToRect(btn.frame, f)) {
                btn.frame = f;
            }
        }
    }

    NSUInteger selectedIdx = (tabBar.selectedItem && count > 0) ? [items indexOfObject:tabBar.selectedItem] : NSNotFound;
    UIView *selPill = [glass viewWithTag:WCDTabSelectedPillTag];
    if (selectedIdx != NSNotFound && count > 0) {
        if (!selPill) {
            selPill = [[UIView alloc] initWithFrame:CGRectZero];
            selPill.tag = WCDTabSelectedPillTag;
            selPill.userInteractionEnabled = NO;
            selPill.layer.cornerCurve = kCACornerCurveContinuous;
            selPill.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
                if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                    return [UIColor colorWithWhite:1.0 alpha:0.14];
                }
                return [UIColor colorWithWhite:0.0 alpha:0.06];
            }];
            [glass.blurView.contentView addSubview:selPill];
        }
        CGFloat slotW = (pillFrame.size.width - pad * 2.0) / (CGFloat)count;
        CGFloat innerH = pillFrame.size.height - pad * 2.0;
        CGRect target = CGRectMake(pad + slotW * (CGFloat)selectedIdx, pad, slotW, innerH);
        selPill.layer.cornerRadius = innerH * 0.5;
        if (CGRectIsEmpty(selPill.frame)) {
            selPill.frame = target;
        } else if (!CGRectEqualToRect(selPill.frame, target)) {
            [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.4 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                selPill.frame = target;
            } completion:nil];
        }
    }
}

static void WCDHookTabBarLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalTabBarLayout)(self, selector);
    WCDEnhanceTabBar(self);
}

static void WCDHookTabBarSetSelectedItem(id self, SEL selector, UITabBarItem *item) {
    ((void (*)(id, SEL, UITabBarItem *))WCDOriginalTabBarSetSelectedItem)(self, selector, item);
    WCDEnhanceTabBar(self);
}

#pragma mark - Chat Input Bar Compatibility

static void WCDFindInputBarComponentsWalk(UIView *view, int depth, UIView **outGrowText, UIView **outMic) {
    if (!view || depth > 10) return;
    NSString *cls = NSStringFromClass(view.class);
    if (outGrowText && !*outGrowText && [cls isEqualToString:@"MMGrowTextView"]) {
        *outGrowText = view;
        return;
    }
    if (outMic && !*outMic && [cls isEqualToString:@"MMGrowDictationIconView"]) {
        *outMic = view;
        return;
    }
    for (UIView *sub in view.subviews) {
        WCDFindInputBarComponentsWalk(sub, depth + 1, outGrowText, outMic);
        if ((!outGrowText || *outGrowText) && (!outMic || *outMic)) return;
    }
}

static UIView *WCDFindCenterCapsuleFallback(UIView *view, UIView *inputBar, int depth) {
    if (!view || view.hidden || depth > 8) return nil;
    CGFloat barW = inputBar.bounds.size.width;
    if (view != inputBar) {
        CGRect r = [view convertRect:view.bounds toView:inputBar];
        if (r.size.width >= 120.0 && r.size.width < barW - 30.0 &&
            r.size.height >= 32.0 && r.size.height <= 180.0 &&
            r.origin.x >= 20.0) {
            return view;
        }
    }
    for (UIView *sub in view.subviews) {
        UIView *found = WCDFindCenterCapsuleFallback(sub, inputBar, depth + 1);
        if (found) return found;
    }
    return nil;
}

static void WCDFindInputBarComponents(UIView *inputBar, UIView **outTextPill,
                                      UIView **outGrowText, UIView **outMic) {
    UIView *growText = nil;
    UIView *mic = nil;
    WCDFindInputBarComponentsWalk(inputBar, 0, &growText, &mic);
    if (outGrowText) *outGrowText = growText;
    if (outMic) *outMic = mic;
    if (outTextPill) {
        CGFloat barW = inputBar.bounds.size.width;
        if (growText) {
            UIView *cur = growText.superview;
            while (cur && cur != inputBar) {
                if (cur.bounds.size.width >= 120.0 && cur.bounds.size.width < barW - 30.0 &&
                    cur.bounds.size.height >= 32.0) {
                    *outTextPill = cur;
                    break;
                }
                cur = cur.superview;
            }
        }
        if (!*outTextPill) {
            *outTextPill = WCDFindCenterCapsuleFallback(inputBar, inputBar, 0);
        }
    }
}

static BOOL WCDIsThirdPartyInputButton(UIView *sub, CGSize size) {
    if (!sub || sub.hidden || sub.alpha < 0.01) return NO;
    if (sub.class != UIButton.class) return NO;
    return (size.width >= 16.0 && size.width <= 44.0 &&
            size.height >= 16.0 && size.height <= 44.0);
}

static void WCDAdjustThirdPartyInputButtons(UIView *inputBar) {
    if (!inputBar || inputBar.hidden || WCDAdjustingInputButtons) return;
    CGRect barBounds = inputBar.bounds;
    if (barBounds.size.width < 220.0 || barBounds.size.height < 36.0) return;

    UIView *textPill = nil;
    UIView *growTextView = nil;
    UIView *micView = nil;
    WCDFindInputBarComponents(inputBar, &textPill, &growTextView, &micView);
    if (!textPill) return;

    CGRect pillRectInBar = [textPill convertRect:textPill.bounds toView:inputBar];
    if (CGRectIsEmpty(pillRectInBar)) return;

    NSMutableArray<UIButton *> *extraBtns = [NSMutableArray array];
    for (UIView *sub in inputBar.subviews) {
        if (WCDIsThirdPartyInputButton(sub, sub.frame.size)) {
            [extraBtns addObject:(UIButton *)sub];
        }
    }
    if (extraBtns.count == 0) return;

    WCDAdjustingInputButtons = YES;
    @try {
        // Place injected buttons between dictation mic (left) and emoji icon (starts at pillW - 38).
        CGFloat pillW = CGRectGetWidth(textPill.bounds);
        CGFloat cursorInPill = pillW - 38.0 - 4.0;
        for (UIButton *btn in extraBtns) {
            CGRect bf = btn.frame;
            CGFloat xInPill = floor(cursorInPill - bf.size.width);
            CGFloat xInBar = pillRectInBar.origin.x + xInPill;
            CGFloat yInBar = floor((barBounds.size.height - bf.size.height) * 0.5);
            CGRect target = CGRectMake(xInBar, yInBar, bf.size.width, bf.size.height);
            if (!CGRectEqualToRect(bf, target)) {
                [UIView performWithoutAnimation:^{
                    if (WCDOriginalUIButtonSetFrame) {
                        ((void (*)(id, SEL, CGRect))WCDOriginalUIButtonSetFrame)(btn, @selector(setFrame:), target);
                    } else {
                        btn.frame = target;
                    }
                }];
            }
            if (extraBtns.count == 1) {
                if (inputBar.subviews.lastObject != btn) [inputBar bringSubviewToFront:btn];
            } else {
                [inputBar bringSubviewToFront:btn];
            }
            cursorInPill = xInPill - 4.0;
        }

        if (micView && !micView.hidden && micView.alpha >= 0.01) {
            CGRect mf = micView.frame;
            CGFloat targetMicX = floor([textPill convertPoint:CGPointMake(cursorInPill, 0)
                                                        toView:micView.superview].x - mf.size.width);
            if (fabs(mf.origin.x - targetMicX) > 0.5) {
                mf.origin.x = targetMicX;
                [UIView performWithoutAnimation:^{
                    if (WCDOriginalDictationSetFrame) {
                        ((void (*)(id, SEL, CGRect))WCDOriginalDictationSetFrame)(micView, @selector(setFrame:), mf);
                    } else {
                        micView.frame = mf;
                    }
                }];
            }
            cursorInPill = [micView.superview convertPoint:CGPointMake(targetMicX, 0)
                                                  toView:textPill].x - 4.0;
        }

        if (growTextView) {
            CGRect gf = growTextView.frame;
            CGFloat rightEdge = [textPill convertPoint:CGPointMake(cursorInPill, 0)
                                               toView:growTextView.superview].x;
            CGFloat maxAllowedWidth = rightEdge - gf.origin.x - 2.0;
            if (maxAllowedWidth > 60.0 && gf.size.width > maxAllowedWidth) {
                gf.size.width = floor(maxAllowedWidth);
                growTextView.frame = gf;
                // Fix: shrinking the text view changes its contentSize, but the
                // input bar already finished this layout pass with the old size,
                // so its height goes stale (bar stays tall with one line of text).
                // Lay the text view out now so contentSize is current, then ask
                // the bar to lay out again so WeChat recomputes its height.
                [growTextView layoutIfNeeded];
                [inputBar setNeedsLayout];
            }
        }
    } @finally {
        WCDAdjustingInputButtons = NO;
    }
}

static UIView *WCDFindViewOfClass(UIView *view, Class cls, int depth) {
    if (!view || depth > 12 || !cls) return nil;
    if ([view isKindOfClass:cls]) return view;
    for (UIView *sub in view.subviews) {
        UIView *found = WCDFindViewOfClass(sub, cls, depth + 1);
        if (found) return found;
    }
    return nil;
}

// Fix: input bar stuck tall with a single line of text. If the grow text view
// holds one line but the bar is much taller, force the text view to re-layout
// and ask the bar to lay out again. Throttled so it cannot loop.
static BOOL WCDAnyTextViewFirstResponder(UIView *view, int depth) {
    if (!view || depth > 25) return NO;
    if ([view isKindOfClass:[UITextView class]] && [view isFirstResponder]) return YES;
    for (UIView *sub in view.subviews) {
        if (WCDAnyTextViewFirstResponder(sub, depth + 1)) return YES;
    }
    return NO;
}

// fix58: the keyboard window is the reliable "user is editing" signal.
// The text view itself is not always reachable (8.0.81 keeps
// MMGrowTextView out of the bar subtree, and the debug dumps show zero
// UITextView in the dumped hierarchy even while typing), so a
// first-responder walk can miss it. But the keyboard window is always
// present while editing. If it is visible, never touch the bar frame:
// that is what made the bar fight WeChat's own layout during paste and
// during the keyboard animation when reopening, so it only snapped back
// ~1s later once the throttle/animation settled.
static BOOL WCDKeyboardVisible(void) {
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (w.hidden || w.alpha < 0.01) continue;
        NSString *cls = NSStringFromClass(w.class);
        if ([cls containsString:@"Keyboard"] || [cls containsString:@"TextEffects"]) return YES;
    }
    return NO;
}

static void WCDResetStuckInputBarHeight(UIView *inputBar) {
    if (!inputBar || inputBar.hidden || WCDAdjustingInputButtons) return;
    // fix57/fix58: never reset while the user is actively editing. Paste
    // (and fast typing) grows the bar to multi-line height in the same
    // layout pass that this hook runs in; the grow text view is not always
    // in the bar subtree in 8.0.81, and the window-wide fallback can miss
    // it or read its text before the paste lands, so a tall bar with a long
    // pasted message was misread as "stuck" and shrunk to 52pt, cutting
    // the text off at the top. Pulling the bar down and reopening it
    // re-ran layout with the text view present, which is why it recovered.
    // The original stuck-bar case this fixes is idle/keyboard-down with an
    // empty bar, where no text view is first responder, so this guard does
    // not weaken it.
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (WCDAnyTextViewFirstResponder(w, 0)) return;
    }
    if (WCDKeyboardVisible()) return;
    static NSTimeInterval lastReset = 0;
    static CGFloat refSingleLineBarH = 0;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - lastReset < 0.5) return;
    CGFloat barH = inputBar.bounds.size.height;
    UIView *textPill = nil;
    UIView *growTextView = nil;
    WCDFindInputBarComponents(inputBar, &textPill, &growTextView, NULL);
    // The dump proves MMGrowTextView is NOT in the bar in 8.0.81 (idle /
    // keyboard-down the bar holds only WeChat's own glass + hidden toolbars).
    // When no text view exists anywhere, the bar cannot hold multi-line text,
    // so a tall bar is stuck, not legitimate: shrink it without needing text.
    if (!growTextView) {
        if (barH <= 64.0) {
            if (barH > 0) refSingleLineBarH = barH;
            return;
        }
        // Also check the whole window: if a grow text view exists elsewhere
        // with multi-line text, leave the bar alone.
        UITextView *anyTV = nil;
        Class growCls = NSClassFromString(@"MMGrowTextView");
        if (growCls) {
            for (UIWindow *w in UIApplication.sharedApplication.windows) {
                anyTV = (UITextView *)WCDFindViewOfClass(w, growCls, 0);
                if (anyTV) break;
            }
        }
        if (anyTV) {
            NSString *t = anyTV.text ?: @"";
            if ([t rangeOfString:@"\n"].location != NSNotFound || t.length >= 30) return;
        }
        lastReset = now;
        CGFloat targetH = refSingleLineBarH > 0 ? refSingleLineBarH : 52.0;
        if (targetH > 0 && targetH < barH) {
            CGRect f = inputBar.frame;
            f.size.height = targetH;
            inputBar.frame = f;
            [inputBar setNeedsLayout];
            [inputBar layoutIfNeeded];
        }
        return;
    }
    if (![growTextView isKindOfClass:[UITextView class]]) return;
    UITextView *tv = (UITextView *)growTextView;
    // Learn the correct single-line height whenever the bar is healthy.
    NSString *text = tv.text ?: @"";
    BOOL textSingleLine = (text.length == 0) ||
        ([text rangeOfString:@"\n"].location == NSNotFound && text.length < 30);
    if (textSingleLine && barH <= 64.0 && barH > 0) {
        refSingleLineBarH = barH;
        return;
    }
    // Stuck: single-line text but the bar is still tall. contentSize itself
    // is stale here, so detect by the text, not by contentSize, and set the
    // frame directly instead of hoping a relayout fixes it.
    if (textSingleLine && barH > 64.0) {
        lastReset = now;
        CGFloat targetH = refSingleLineBarH > 0 ? refSingleLineBarH : 0;
        if (targetH <= 0) {
            CGFloat pillH = textPill ? textPill.bounds.size.height : 36.0;
            targetH = pillH + 16.0;
        }
        if (targetH > 0 && targetH < barH) {
            CGRect f = inputBar.frame;
            f.size.height = targetH;
            inputBar.frame = f;
            [tv invalidateIntrinsicContentSize];
            [tv layoutIfNeeded];
            [inputBar setNeedsLayout];
            [inputBar layoutIfNeeded];
        }
    }
}

static void WCDHookUIButtonSetFrame(id self, SEL selector, CGRect frame) {
    if (!WCDAdjustingInputButtons && WCDInputToolViewBarClass && [(id)self class] == UIButton.class) {
        UIView *btn = (UIView *)self;
        UIView *sv = btn.superview;
        if (sv && [sv isKindOfClass:WCDInputToolViewBarClass] &&
            frame.size.width >= 16.0 && frame.size.width <= 44.0 &&
            frame.size.height >= 16.0 && frame.size.height <= 44.0) {
            UIView *textPill = nil;
            WCDFindInputBarComponents(sv, &textPill, NULL, NULL);
            if (textPill && sv.bounds.size.width >= 220.0 && sv.bounds.size.height >= 36.0) {
                CGRect pillRectInBar = [textPill convertRect:textPill.bounds toView:sv];
                if (!CGRectIsEmpty(pillRectInBar)) {
                    CGFloat pillW = CGRectGetWidth(textPill.bounds);
                    CGFloat xInPill = floor(pillW - 38.0 - 4.0 - frame.size.width);
                    CGRect target = CGRectMake(pillRectInBar.origin.x + xInPill,
                                               floor((sv.bounds.size.height - frame.size.height) * 0.5),
                                               frame.size.width, frame.size.height);
                    [UIView performWithoutAnimation:^{
                        ((void (*)(id, SEL, CGRect))WCDOriginalUIButtonSetFrame)(self, selector, target);
                    }];
                    WCDAdjustThirdPartyInputButtons(sv);
                    return;
                }
            }
        }
    }
    ((void (*)(id, SEL, CGRect))WCDOriginalUIButtonSetFrame)(self, selector, frame);
}

static UIView *WCDContainingInputToolBar(UIView *view) {
    if (!WCDInputToolViewBarClass) return nil;
    UIView *cur = view.superview;
    int depth = 0;
    while (cur && depth < 10) {
        if ([cur isKindOfClass:WCDInputToolViewBarClass]) return cur;
        cur = cur.superview;
        depth++;
    }
    return nil;
}

static void WCDHookNativeGlassLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalNativeGlassLayout)(self, selector);
    UIView *inputBar = WCDContainingInputToolBar(self);
    if (inputBar) WCDAdjustThirdPartyInputButtons(inputBar);
}

static void WCDHookDictationSetFrame(id self, SEL selector, CGRect frame) {
    if (!WCDAdjustingInputButtons && !CGRectIsEmpty(frame)) {
        UIView *mic = (UIView *)self;
        UIView *inputBar = WCDContainingInputToolBar(mic);
        if (inputBar && !inputBar.hidden && inputBar.bounds.size.width >= 220.0) {
            UIView *textPill = nil;
            WCDFindInputBarComponents(inputBar, &textPill, NULL, NULL);
            if (textPill && mic.superview == textPill) {
                CGFloat cursorInPill = CGRectGetWidth(textPill.bounds) - 38.0 - 4.0;
                BOOL hasExtra = NO;
                for (UIView *sub in inputBar.subviews) {
                    if (WCDIsThirdPartyInputButton(sub, sub.frame.size)) {
                        hasExtra = YES;
                        cursorInPill = floor(cursorInPill - sub.frame.size.width) - 4.0;
                    }
                }
                if (hasExtra) {
                    CGFloat targetMicX = floor(cursorInPill - frame.size.width);
                    if (targetMicX > 60.0) {
                        frame.origin.x = targetMicX;
                    }
                    [UIView performWithoutAnimation:^{
                        ((void (*)(id, SEL, CGRect))WCDOriginalDictationSetFrame)(self, selector, frame);
                    }];
                    return;
                }
            }
        }
    }
    ((void (*)(id, SEL, CGRect))WCDOriginalDictationSetFrame)(self, selector, frame);
}

static void WCDHookLayoutDictationIcon(id self, SEL selector, id growTextView, id dictationIconView) {
    ((void (*)(id, SEL, id, id))WCDOriginalLayoutDictationIcon)(self, selector, growTextView, dictationIconView);
    if (!WCDInputToolViewBarClass || ![self isKindOfClass:UIView.class]) return;
    UIView *toolView = (UIView *)self;
    for (UIView *sub in toolView.subviews) {
        if ([sub isKindOfClass:WCDInputToolViewBarClass]) {
            WCDAdjustThirdPartyInputButtons(sub);
            return;
        }
    }
}

static void WCDHookInputToolBarLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalInputToolBarLayout)(self, selector);
    WCDAdjustThirdPartyInputButtons(self);
    WCDResetStuckInputBarHeight(self);
}

static void WCDHookInputToolBarAddSubview(id self, SEL selector, UIView *subview) {
    ((void (*)(id, SEL, UIView *))WCDOriginalInputToolBarAddSubview)(self, selector, subview);
    if (subview && subview.class == UIButton.class) {
        WCDAdjustThirdPartyInputButtons(self);
    }
}

#pragma mark - Search Bar Layout

static id WCDObjectProperty(id object, const char *name) {
    SEL selector = sel_registerName(name);
    Method method = class_getInstanceMethod(object_getClass(object), selector);
    if (!WCDMethodMatches(method, @encode(id), 2, NULL)) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static UIView *WCDViewProperty(id object, const char *name) {
    id value = WCDObjectProperty(object, name);
    if ([value isKindOfClass:UIBarButtonItem.class]) value = [(UIBarButtonItem *)value customView];
    return [value isKindOfClass:UIView.class] ? value : nil;
}

static BOOL WCDViewIsVisibleIn(UIView *view, UIView *ancestor) {
    for (UIView *current = view; current; current = current.superview) {
        if (current.hidden || current.alpha < 0.01) return NO;
        if (current == ancestor) return YES;
    }
    return NO;
}

static void WCDMountWechatCapsule(UIView *view) {
    if (!view || CGRectIsEmpty(view.bounds)) return;
    if (!WCDIsBelowIOS26()) {
        Class corners = NSClassFromString(@"WCCornerConfiguration");
        id capsule = WCDObjectProperty(corners, "capsuleConfiguration");
        id configuration = WCDObjectProperty(capsule, "uiCornerConfiguration");
        SEL apply = sel_registerName("setCornerConfiguration:");
        if (configuration && WCDMethodMatches(class_getInstanceMethod(object_getClass(view), apply),
                                              @encode(void), 3, @encode(id))) {
            id previous = WCDObjectProperty(view, "cornerConfiguration");
            if (![previous isEqual:configuration]) {
                ((void (*)(id, SEL, id))objc_msgSend)(view, apply, configuration);
            }
            return;
        }
    }
    // This is WeChat's capsule compatibility implementation for older UIKit.
    Class stylerClass = NSClassFromString(@"MpNativeGlassView");
    SEL apply = sel_registerName("applyCapsuleTo:");
    if (![stylerClass isSubclassOfClass:UIView.class] ||
        !WCDMethodMatches(class_getInstanceMethod(stylerClass, apply), @encode(void), 3, @encode(id))) return;
    static UIView *styler;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ styler = [[stylerClass alloc] initWithFrame:CGRectZero]; });
    ((void (*)(id, SEL, id))objc_msgSend)(styler, apply, view);
}

static BOOL WCDIsSearchBackAction(NSString *action) {
    return [@[@"onNavigationBackItemClick:", @"onNavigationBackItemClick", @"onLeftBarButtonClick:",
              @"onBackButtonClick:", @"onBackButtonClick", @"backButtonClicked", @"backButtonClicked:",
              @"onVerticalBarBackClicked", @"onLeftBackButtonClick:", @"onBackBtnClick:",
              @"onBackBtnClick"] containsObject:action];
}

static UIControl *WCDFindSearchBackControl(UIView *view, NSUInteger depth, BOOL skipSearchBars) {
    if (!view || view.hidden || view.alpha < 0.01 || depth == 0) return nil;
    if (skipSearchBars && ([view isKindOfClass:WCDSearchBarClass] || [view isKindOfClass:UISearchBar.class])) return nil;
    if ([view isKindOfClass:UIControl.class]) {
        UIControl *control = (UIControl *)view;
        for (id target in control.allTargets) {
            UIControlEvents events[] = {UIControlEventTouchUpInside, UIControlEventPrimaryActionTriggered};
            for (NSUInteger index = 0; index < sizeof(events) / sizeof(events[0]); index++) {
                for (NSString *action in [control actionsForTarget:target forControlEvent:events[index]]) {
                    if (WCDIsSearchBackAction(action)) return control;
                }
            }
        }
    }
    for (UIView *subview in view.subviews) {
        UIControl *control = WCDFindSearchBackControl(subview, depth - 1, skipSearchBars);
        if (control) return control;
    }
    return nil;
}

static char WCDSearchNavGlassKey;

static void WCDMountSearchBackGlass(UIView *item, UIView *bar) {
    if (!WCDViewIsVisibleIn(item, bar) || CGRectIsEmpty(item.bounds)) return;
    UIView *host = item;
    for (UIView *ancestor = host; ancestor && ancestor != bar; ancestor = ancestor.superview) {
        if ([ancestor isKindOfClass:NSClassFromString(@"WCGlassEffectView")]) return;
        UIView *existing = objc_getAssociatedObject(ancestor, &WCDSearchNavGlassKey);
        if (existing && WCDViewIsVisibleIn(existing, ancestor)) return;
        if ([ancestor viewWithTag:0x57434c47].superview == ancestor || WCDOwnedGlass(ancestor)) return;
    }

    // WeChat uses this attachment for its own floating capsule buttons.
    SEL attach = sel_registerName("attachCapsuleGlassBackgroundToEntryView:");
    if (!WCDMethodMatches(class_getClassMethod(UIView.class, attach), @encode(id), 3, @encode(id))) return;
    id plate;
    BOOL previous = WCDMountingSearchNavGlass;
    WCDMountingSearchNavGlass = WCDIsBelowIOS26();
    @try {
        plate = ((id (*)(id, SEL, UIView *))objc_msgSend)(UIView.class, attach, host);
    } @finally {
        WCDMountingSearchNavGlass = previous;
    }
    if ([plate isKindOfClass:UIView.class]) {
        objc_setAssociatedObject(host, &WCDSearchNavGlassKey, plate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static UIView *WCDSearchBackBeforeBox(UIView *view, UIView *bar, UIView *box, NSUInteger depth) {
    if (!view || view == box || view.hidden || view.alpha < 0.01 || depth == 0) return nil;
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        CGRect buttonRect = [button convertRect:button.bounds toView:bar];
        CGRect boxRect = [box convertRect:box.bounds toView:bar];
        BOOL rightToLeft = bar.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
        BOOL before = rightToLeft ? CGRectGetMinX(buttonRect) >= CGRectGetMaxX(boxRect) - 1.0
                                  : CGRectGetMaxX(buttonRect) <= CGRectGetMinX(boxRect) + 1.0;
        if (before && CGRectGetWidth(buttonRect) > 0 && CGRectGetHeight(buttonRect) > 0 &&
            CGRectGetMidY(buttonRect) >= CGRectGetMinY(boxRect) && CGRectGetMidY(buttonRect) <= CGRectGetMaxY(boxRect) &&
            (button.currentImage || button.configuration.image) && button.currentTitle.length == 0 &&
            button.configuration.title.length == 0 && button.configuration.attributedTitle.length == 0) return button;
    }
    for (UIView *subview in view.subviews) {
        UIView *button = WCDSearchBackBeforeBox(subview, bar, box, depth - 1);
        if (button) return button;
    }
    return nil;
}

static void WCDStyleSearchBar(UIView *bar) {
    UIView *box = WCDViewProperty(bar, "searchBoxContainer");
    if (WCDViewIsVisibleIn(box, bar)) WCDMountWechatCapsule(box);

    UIView *back = WCDViewProperty(bar, "leftBarButtonItem");
    if (!WCDViewIsVisibleIn(back, bar)) back = WCDFindSearchBackControl(bar, 6, NO);
    if (!back && WCDViewIsVisibleIn(box, bar)) back = WCDSearchBackBeforeBox(bar, bar, box, 6);
    WCDMountSearchBackGlass(back, bar);
}

static CGFloat WCDHookSearchBackdropProgress(id self, SEL selector) {
    return 0.0;
}

static UIView *WCDHookBrandSearchHeader(id self, SEL selector, UIViewController *owner) {
    UIView *header = ((UIView *(*)(id, SEL, UIViewController *))WCDOriginalBrandSearchHeader)(self, selector, owner);
    if (![owner isKindOfClass:NSClassFromString(@"BrandSessionViewController")] ||
        ![header isKindOfClass:WCDSearchBarClass]) return header;

    SEL apply = sel_registerName("applyLiquidGlassRedesignMainTabStyle");
    if (WCDMethodMatches(class_getInstanceMethod(object_getClass(header), apply), @encode(void), 2, NULL)) {
        ((void (*)(id, SEL))objc_msgSend)(header, apply);
    }
    return header;
}

static void WCDHookSearchBarLayoutSubviews(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalSearchBarLayout)(self, selector);
    if (WCDIsBelowIOS26() && object_getClass(self) == WCDSearchBarClass) {
        SEL unified = sel_registerName("setUnifiedSearchBarVisualStyleEnabled:");
        if (WCDMethodMatches(class_getInstanceMethod(WCDSearchBarClass, unified), @encode(void), 3, @encode(BOOL))) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(self, unified, YES);
        }
    }
    WCDStyleSearchBar(self);
}

static void WCDHookSearchLeftItem(id self, SEL selector, UIBarButtonItem *item) {
    ((void (*)(id, SEL, UIBarButtonItem *))WCDOriginalSearchLeftItem)(self, selector, item);
    [self setNeedsLayout];
}

static void WCDHookSearchScreenLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalSearchScreenLayout)(self, selector);
    UIView *container = WCDViewProperty(self, "navBarContainerView");
    if (!container.window || container.hidden) return;

    UIView *back = WCDFindSearchBackControl(container, 6, YES);
    UIView *icon = WCDViewProperty(self, "backIconView");
    if (!back && WCDViewIsVisibleIn(icon, container)) {
        for (UIView *host = icon; host && host != container; host = host.superview) {
            if ([host isKindOfClass:WCDSearchBarClass] || [host isKindOfClass:UISearchBar.class]) break;
            if ([host isKindOfClass:UIControl.class] ||
                (host.userInteractionEnabled && host.gestureRecognizers.count > 0)) {
                back = host;
                break;
            }
        }
    }
    WCDMountSearchBackGlass(back, container);
}

static void WCDHookLegacySearchBarLayout(id self, SEL selector) {
    SEL capsule = sel_registerName("setCapsuleStyleEnabled:");
    if (WCDMethodMatches(class_getInstanceMethod(object_getClass(self), capsule),
                         @encode(void), 3, @encode(BOOL))) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self, capsule, YES);
    }
    ((void (*)(id, SEL))WCDOriginalLegacySearchBarLayout)(self, selector);
    UIView *field = WCDViewProperty(self, "getTextField");
    if (WCDViewIsVisibleIn(field, self)) {
        Class util = NSClassFromString(@"ContactUIUtil");
        SEL appearance = sel_registerName("layoutDuoSearchBarAppearance:");
        if (WCDMethodMatches(class_getClassMethod(util, appearance), @encode(void), 3, @encode(id))) {
            ((void (*)(id, SEL, id))objc_msgSend)(util, appearance, self);
        }
        WCDMountWechatCapsule(field);
    }

    UIView *back = WCDFindSearchBackControl(self, 6, NO);
    WCDMountSearchBackGlass(back, self);
}

static void WCDHookWebSearchBarLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalWebSearchBarLayout)(self, selector);
    WCDStyleSearchBar(self);
}

static BOOL WCDHookWebSearchCapsuleEnabled(id self, SEL selector) {
    return YES;
}

static void WCDHookContactsImportCellLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalContactsImportCellLayout)(self, selector);
    UIView *button = WCDViewProperty(self, "addButton");
    if (WCDViewIsVisibleIn(button, self)) WCDMountWechatCapsule(button);
}

static UIColor *WCDAddFriendDarkBackground(UIViewController *controller) {
    if (controller.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark) return nil;
    id color = WCDObjectProperty(NSClassFromString(@"WCColor"), "BG_Layer_2");
    return [color isKindOfClass:UIColor.class] ? color : nil;
}

static void WCDHookAddFriendUpdateSearchBar(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalAddFriendUpdateSearchBar)(self, selector);
    UIViewController *controller = self;
    UIColor *background = WCDAddFriendDarkBackground(controller);
    if (!background) return;

    controller.viewIfLoaded.backgroundColor = background;
    WCDViewProperty(self, "realView").backgroundColor = background;
    WCDViewProperty(self, "extendedContentView").backgroundColor = background;

    Ivar infoIvar = class_getInstanceVariable(object_getClass(self), "m_tableViewInfo");
    id info = infoIvar ? object_getIvar(self, infoIvar) : nil;
    UIView *table = WCDViewProperty(info, "getTableView");
    table.backgroundColor = background;
    if ([table isKindOfClass:UITableView.class]) ((UITableView *)table).backgroundView.backgroundColor = background;

    id state = WCDObjectProperty(self, "duoAdaptationState");
    WCDViewProperty(state, "redesignSearchBar").backgroundColor = background;
}

static UIColor *WCDHookAddFriendListColor(id self, SEL selector) {
    return WCDAddFriendDarkBackground(self) ?:
        ((UIColor *(*)(id, SEL))WCDOriginalAddFriendListColor)(self, selector);
}

static UIColor *WCDHookAddFriendNavigationColor(id self, SEL selector) {
    return WCDAddFriendDarkBackground(self) ?:
        ((UIColor *(*)(id, SEL))WCDOriginalAddFriendNavigationColor)(self, selector);
}

#pragma mark - Table Cell Forwarding Shim

@interface WCDNilTextShim : NSObject
+ (instancetype)shared;
- (NSString *)text;
@end

@implementation WCDNilTextShim
+ (instancetype)shared {
    static WCDNilTextShim *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[WCDNilTextShim alloc] init]; });
    return instance;
}
- (NSString *)text { return nil; }
@end

static id WCDHookUIViewForwardingTarget(id self, SEL selector, SEL aSelector) {
    if (aSelector == @selector(text)) {
        UIView *cur = [(UIView *)self superview];
        int depth = 0;
        while (cur && depth < 5) {
            if ([cur isKindOfClass:UITableViewCell.class]) {
                return [WCDNilTextShim shared];
            }
            cur = cur.superview;
            depth++;
        }
    }
    return ((id (*)(id, SEL, SEL))WCDOriginalUIViewForwardingTarget)(self, selector, aSelector);
}

#pragma mark - Sidebar Snapshot (iOS < 26)

static CGRect WCDSidebarCropRect(UIView *view, UIWindow *window, CGRect pageRect) {
    if (!WCDViewIsVisibleIn(view, window)) return CGRectNull;
    CGRect rect = [view convertRect:view.bounds toView:window];
    if (CGRectIsEmpty(rect) || !CGRectContainsRect(pageRect, rect)) return CGRectNull;
    return CGRectOffset(rect, -pageRect.origin.x, -pageRect.origin.y);
}

static UIImage *WCDCaptureSidebarPage(id<UIViewControllerContextTransitioning> transition,
                                      WCDSidebarCapture *capture) {
    if (!NSThread.isMainThread) return nil;
    UIViewController *from = [transition viewControllerForKey:UITransitionContextFromViewControllerKey];
    UIViewController *owner = from.tabBarController ?: from.navigationController ?: from;
    UIView *source = owner.viewIfLoaded;
    UIWindow *window = source.window;
    if (!window || !WCDViewIsVisibleIn(source, window)) return nil;

    CGRect rect = [source convertRect:source.bounds toView:window];
    if (CGRectIsEmpty(rect) || !CGRectContainsRect(window.bounds, rect)) return nil;

    UITabBarController *tabs = [owner isKindOfClass:UITabBarController.class] ? (UITabBarController *)owner : nil;
    UINavigationController *nav = [from isKindOfClass:UINavigationController.class]
        ? (UINavigationController *)from : from.navigationController;
    if (!nav && [tabs.selectedViewController isKindOfClass:UINavigationController.class]) {
        nav = (UINavigationController *)tabs.selectedViewController;
    }
    capture->navigationRect = WCDSidebarCropRect(nav.navigationBar, window, rect);
    capture->tabBarRect = WCDSidebarCropRect(tabs.tabBar, window, rect);

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = window.screen.scale;
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:rect.size format:format];
    __block BOOL drawn = NO;
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [[UIColor.systemBackgroundColor resolvedColorWithTraitCollection:source.traitCollection] setFill];
        UIRectFill((CGRect){CGPointZero, rect.size});
        CGRect windowFrame = CGRectOffset(window.bounds, -rect.origin.x, -rect.origin.y);
        drawn = [window drawViewHierarchyInRect:windowFrame afterScreenUpdates:NO];
    }];
    return drawn ? image : nil;
}

static void WCDRunSidebarPush(id self, SEL selector, id<UIViewControllerContextTransitioning> transition,
                              IMP original, BOOL usePreset) {
    WCDSidebarCapture capture = {.navigationRect = CGRectNull, .tabBarRect = CGRectNull};
    __attribute__((objc_precise_lifetime)) UIImage *page = WCDCaptureSidebarPage(transition, &capture);
    capture.page = page;
    WCDSidebarCapture *previous = WCDCurrentSidebarCapture;
    WCDCurrentSidebarCapture = &capture;
    id preset = usePreset ? WCDObjectProperty(self, "presetSnapshotImage") : nil;
    SEL setPreset = sel_registerName("setPresetSnapshotImage:");
    BOOL replacePreset = page && [preset isKindOfClass:UIImage.class] &&
        fabs(page.size.width - ((UIImage *)preset).size.width) * page.scale <= 1.0 &&
        fabs(page.size.height - ((UIImage *)preset).size.height) * page.scale <= 1.0 &&
        WCDMethodMatches(class_getInstanceMethod(object_getClass(self), setPreset), @encode(void), 3, @encode(id));
    @try {
        if (replacePreset) ((void (*)(id, SEL, id))objc_msgSend)(self, setPreset, page);
        ((void (*)(id, SEL, id))original)(self, selector, transition);
    } @finally {
        WCDCurrentSidebarCapture = previous;
        if (replacePreset) ((void (*)(id, SEL, id))objc_msgSend)(self, setPreset, preset);
    }
}

static void WCDHookSidebarPush(id self, SEL selector, id<UIViewControllerContextTransitioning> transition) {
    WCDRunSidebarPush(self, selector, transition, WCDOriginalSidebarPush, NO);
}

static void WCDHookMiniTaskPush(id self, SEL selector, id<UIViewControllerContextTransitioning> transition) {
    WCDRunSidebarPush(self, selector, transition, WCDOriginalMiniTaskPush, YES);
}

static UIImage *WCDCropSidebarBar(UIImage *page, CGRect rect, UIImage *original) {
    if (!page.CGImage || !original || CGRectIsNull(rect)) return original;
    CGFloat scale = page.scale;
    if (fabs(rect.size.width - original.size.width) * scale > 1.0 ||
        fabs(rect.size.height - original.size.height) * scale > 1.0) return original;
    CGRect pixels = CGRectApplyAffineTransform(rect, CGAffineTransformMakeScale(scale, scale));
    CGImageRef crop = CGImageCreateWithImageInRect(page.CGImage, pixels);
    if (!crop) return original;
    UIImage *image = [UIImage imageWithCGImage:crop scale:scale orientation:UIImageOrientationUp];
    CGImageRelease(crop);
    return image;
}

static UIImage *WCDHookSidebarSnapshot(id self, SEL selector, UIImage *content, UIImage *navigation,
                                       CGRect navigationFrame, UIImage *tabBar, CGFloat width, CGFloat height) {
    WCDSidebarCapture *capture = WCDCurrentSidebarCapture;
    UIImage *page = capture ? capture->page : nil;
    if (page && fabs(page.size.width - width) * page.scale < 1.0 &&
        fabs(page.size.height - height) * page.scale < 1.0) {
        return page;
    }
    if (page) {
        navigation = WCDCropSidebarBar(page, capture->navigationRect, navigation);
        tabBar = WCDCropSidebarBar(page, capture->tabBarRect, tabBar);
    }
    return ((UIImage *(*)(id, SEL, UIImage *, UIImage *, CGRect, UIImage *, CGFloat, CGFloat))
            WCDOriginalSidebarSnapshot)(self, selector, content, navigation, navigationFrame, tabBar, width, height);
}

static UIImage *WCDHookMiniTaskSnapshot(id self, SEL selector, UIImage *content, UIImage *tabBar,
                                        BOOL autoNav, CGSize canvas) {
    WCDSidebarCapture *capture = WCDCurrentSidebarCapture;
    UIImage *page = capture ? capture->page : nil;
    CGSize size = canvas.width > 0 && canvas.height > 0 ? canvas : content.size;
    if (page && fabs(page.size.width - size.width) * page.scale < 1.0 &&
        fabs(page.size.height - size.height) * page.scale < 1.0) {
        return page;
    }
    if (page) tabBar = WCDCropSidebarBar(page, capture->tabBarRect, tabBar);
    return ((UIImage *(*)(id, SEL, UIImage *, UIImage *, BOOL, CGSize))WCDOriginalMiniTaskSnapshot)
        (self, selector, content, tabBar, autoNav, canvas);
}

#pragma mark - Existing View Sweep

static void WCDCleanExistingViews(UIView *view) {
    if (!view) return;
    if (WCDBarItemCustomViewClass && [view isKindOfClass:WCDBarItemCustomViewClass]) {
        WCDEnhanceBarItemView(view);
    }
    if (WCDRightTopMenuBtnClass && [view isKindOfClass:WCDRightTopMenuBtnClass]) {
        WCDEnhanceBarItemView(view);
    }
    if (WCDIsBelowIOS26()) {
        if (WCDSoftEdgeViewClass && [view isKindOfClass:WCDSoftEdgeViewClass]) {
            WCDDisableBrokenBackdrop(view);
        }
        if (WCDBizGlassViewClass && [view isKindOfClass:WCDBizGlassViewClass]) {
            WCDHideBizGlassView(view);
        }
        if (WCDFallbackContainerClass && [view isKindOfClass:WCDFallbackContainerClass]) {
            WCDEnhanceFallbackContainer(view);
        }
        if (WCDTabBarClass && [view isKindOfClass:WCDTabBarClass]) {
            WCDEnhanceTabBar((UITabBar *)view);
        }
    }
    for (UIView *subview in view.subviews) {
        WCDCleanExistingViews(subview);
    }
}

#pragma mark - Top Safe-Area Fix (iOS < 26)

static UIWindow *WCDMainWindow(void) {
    if (WCDHasMainWindow) {
        id window = ((id (*)(id, SEL))objc_msgSend)(WCDUiUtil, NSSelectorFromString(@"mainWindow"));
        if ([window isKindOfClass:UIWindow.class] && ![window isHidden]) return window;
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow && !window.hidden && window.windowLevel == UIWindowLevelNormal) return window;
        }
    }
    return nil;
}

static UINavigationBar *WCDNavigationBar(UIViewController *controller) {
    UIView *view = controller.viewIfLoaded;
    UIWindow *window = view.window;
    UINavigationController *nav = controller.navigationController;
    UINavigationBar *bar = nav.navigationBar;
    if (!window || !UIInterfaceOrientationIsPortrait(window.windowScene.interfaceOrientation) ||
        controller.prefersStatusBarHidden || nav.navigationBarHidden || bar.hidden ||
        !bar || bar.alpha <= 0 || bar.window != window) return nil;
    return bar;
}

static CGFloat WCDCorrectStatusHeight(CGFloat original, UIInterfaceOrientation requested) {
    if (!NSThread.isMainThread || WCDMeasuringStatus ||
        UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return original;
    WCDMeasuringStatus = YES;
    @try {
        UIViewController *controller = (__bridge id)WCDPageContext;
        UIWindow *window = controller.viewIfLoaded.window ?: WCDMainWindow();
        if (!window || !UIInterfaceOrientationIsPortrait(window.windowScene.interfaceOrientation) ||
            controller.prefersStatusBarHidden) return original;
        UIStatusBarManager *manager = window.windowScene.statusBarManager;
        if (!manager || (manager.statusBarHidden && !WCDNavigationBar(controller))) return original;
        UIView *navigationView = controller.navigationController.viewIfLoaded;
        if (navigationView.window == window) {
            CGRect navigationFrame = [navigationView convertRect:navigationView.bounds toView:window];
            if (fabs(CGRectGetMinY(navigationFrame) - CGRectGetMinY(window.bounds)) >
                1.0 / window.screen.scale) return original;
        }
        UIInterfaceOrientation current = window.windowScene.interfaceOrientation;
        if (requested != UIInterfaceOrientationUnknown && requested != current) return original;
        CGFloat statusTop = 0;
        if (!manager.statusBarHidden && !CGRectIsEmpty(manager.statusBarFrame)) {
            CGRect frame = [window convertRect:manager.statusBarFrame
                           fromCoordinateSpace:window.windowScene.coordinateSpace];
            CGRect overlap = CGRectIntersection(window.bounds, frame);
            if (!CGRectIsNull(overlap) && !CGRectIsEmpty(overlap)) {
                statusTop = CGRectGetMaxY(overlap) - CGRectGetMinY(window.bounds);
            }
        }
        return WCDStatusFloor(original, window.safeAreaInsets.top, statusTop);
    } @finally {
        WCDMeasuringStatus = NO;
    }
}

static CGFloat WCDStatusHeight(id self, SEL selector, NSInteger orientation) {
    CGFloat original = ((CGFloat (*)(id, SEL, NSInteger))WCDOriginalStatus)(self, selector, orientation);
    return WCDCorrectStatusHeight(original, (UIInterfaceOrientation)orientation);
}

static CGFloat WCDPageHeight(UIViewController *controller, SEL selector, IMP implementation,
                             BOOL isStatusHeight) {
    if (!NSThread.isMainThread) return ((CGFloat (*)(id, SEL))implementation)(controller, selector);
    void *previous = WCDPageContext;
    WCDPageContext = (__bridge void *)controller;
    @try {
        CGFloat original = ((CGFloat (*)(id, SEL))implementation)(controller, selector);
        if (isStatusHeight) return WCDCorrectStatusHeight(original, UIInterfaceOrientationUnknown);
        if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone ||
            !(controller.edgesForExtendedLayout & UIRectEdgeTop)) return original;
        UINavigationBar *bar = WCDNavigationBar(controller);
        if (!bar || (!bar.translucent && !controller.extendedLayoutIncludesOpaqueBars)) return original;
        UIView *view = controller.viewIfLoaded;
        CGRect frame = [bar convertRect:bar.bounds toView:view];
        if (CGRectIsEmpty(CGRectIntersection(view.bounds, frame))) return original;
        return WCDContentFloor(original, CGRectGetMinY(frame), CGRectGetMaxY(frame),
                               CGRectGetMinY(view.bounds), CGRectGetMaxY(view.bounds));
    } @finally {
        WCDPageContext = previous;
    }
}

static CGFloat WCDContentHeight(id self, SEL selector) {
    return WCDPageHeight(self, selector, WCDOriginalContent, NO);
}
static CGFloat WCDSafeTopHeight(id self, SEL selector) {
    return WCDPageHeight(self, selector, WCDOriginalSafeTop, NO);
}
static CGFloat WCDTranslucentHeight(id self, SEL selector) {
    return WCDPageHeight(self, selector, WCDOriginalTranslucent, NO);
}
static CGFloat WCDPageStatusHeight(id self, SEL selector) {
    return WCDPageHeight(self, selector, WCDOriginalPageStatus, YES);
}

static void WCDInvalidateLayout(UIViewController *controller) {
    [controller.viewIfLoaded setNeedsLayout];
    for (UIViewController *child in controller.childViewControllers) WCDInvalidateLayout(child);
    if (controller.presentedViewController) WCDInvalidateLayout(controller.presentedViewController);
}

#pragma mark - Long-Press Menu Glass + Pressed Variant (fix61)

// fix61: underlying hooks, replacing fix59/60 signature detection.
// The debug dump (1797149095) identified the panel: MMMenuContentView
// with MMMenuItemsScrollView inside. fix60's overlay approach flickered
// between empty glass and original: WCDAttachFauxGlass hid the menu's
// own visual-effect views (items gone), and WeChat reset the panel
// background in layout after the one-time clear (black back). Now the
// panel class itself is hooked: every layout pass re-clears its solid
// background and keeps the glass as the panel's own background, items
// scroll view brought to front, nothing hidden. The pressed/highlight
// bubble variant is force-hidden at setHidden: so long-press can never
// unhide the original-shape translucent bubble over ours.

static IMP WCDOriginalMenuLayout;
static IMP WCDOriginalMenuDidMove;
static IMP WCDOriginalYYAsyncSetHidden;

// fix62: the black fill survived fix61's direct-subview clearing, so it
// lives deeper (scroll content) or is a dark visual-effect material.
// Clear every full-size background in the panel subtree and remove the
// effect from full-size effect views (content stays, material goes).
// Item-sized views are never touched.
static void WCDClearMenuBackgrounds(UIView *view, UIView *panel, int *budget) {
    if (!view || *budget <= 0) return;
    (*budget)--;
    if ([view isKindOfClass:WCDFauxGlassView.class]) return;
    BOOL fullSize = view.bounds.size.width >= panel.bounds.size.width * 0.9 &&
                    view.bounds.size.height >= panel.bounds.size.height * 0.7;
    if (fullSize) {
        view.backgroundColor = UIColor.clearColor;
        view.layer.backgroundColor = UIColor.clearColor.CGColor;
        for (CALayer *sublayer in view.layer.sublayers) {
            if ([sublayer isKindOfClass:CAShapeLayer.class] &&
                sublayer.bounds.size.width >= panel.bounds.size.width * 0.9) {
                ((CAShapeLayer *)sublayer).fillColor = UIColor.clearColor.CGColor;
            }
        }
        if ([view isKindOfClass:UIVisualEffectView.class] &&
            ![NSStringFromClass(view.class) isEqualToString:@"WCGlassEffectView"]) {
            ((UIVisualEffectView *)view).effect = nil;
        }
    }
    for (UIView *sub in view.subviews) WCDClearMenuBackgrounds(sub, panel, budget);
}

// fix85: Apple-style menu transition. Open springs from 60% scale
// with overshoot; close shrinks back faster. Removal is intercepted
// so the close animation can play before the panel actually leaves.
static char WCDMenuAnimatedKey;
static char WCDMenuClosingKey;

static void WCDAnimateMenuOpen(UIView *panel) {
    if (objc_getAssociatedObject(panel, &WCDMenuAnimatedKey)) return;
    objc_setAssociatedObject(panel, &WCDMenuAnimatedKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    panel.alpha = 0;
    panel.transform = CGAffineTransformConcat(
        CGAffineTransformMakeScale(0.85, 0.85),
        CGAffineTransformMakeTranslation(0, -8));
    [UIView animateWithDuration:0.38 delay:0
        usingSpringWithDamping:0.72 initialSpringVelocity:0.6
        options:UIViewAnimationOptionAllowUserInteraction
        animations:^{
            panel.alpha = 1;
            panel.transform = CGAffineTransformIdentity;
        } completion:nil];
}

static IMP WCDOriginalMenuRemove;
static void WCDHookMenuRemove(id self, SEL selector) {
    UIView *panel = (UIView *)self;
    if (!panel.window || panel.alpha == 0 ||
        objc_getAssociatedObject(panel, &WCDMenuClosingKey)) {
        ((void (*)(id, SEL))WCDOriginalMenuRemove)(self, selector);
        return;
    }
    objc_setAssociatedObject(panel, &WCDMenuClosingKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    panel.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.38 delay:0
        usingSpringWithDamping:0.72 initialSpringVelocity:0.6
        options:0
        animations:^{
            panel.alpha = 0;
            panel.transform = CGAffineTransformConcat(
                CGAffineTransformMakeScale(0.85, 0.85),
                CGAffineTransformMakeTranslation(0, -8));
        } completion:^(BOOL finished) {
            ((void (*)(id, SEL))WCDOriginalMenuRemove)(self, selector);
            panel.alpha = 1;
            panel.transform = CGAffineTransformIdentity;
            panel.userInteractionEnabled = YES;
            objc_setAssociatedObject(panel, &WCDMenuClosingKey, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(panel, &WCDMenuAnimatedKey, nil,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }];
}


// fix101: tapping outside makes WeChat fade the panel itself; add
// the shrink-back transform alongside that fade.
static IMP WCDOriginalMenuSetAlpha;
static void WCDHookMenuSetAlpha(id self, SEL selector, CGFloat alpha) {
    UIView *panel = (UIView *)self;
    if (alpha < 0.99 && panel.alpha >= 0.99 && panel.window &&
        !objc_getAssociatedObject(panel, &WCDMenuClosingKey)) {
        objc_setAssociatedObject(panel, &WCDMenuClosingKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [UIView animateWithDuration:0.38 delay:0
            usingSpringWithDamping:0.72 initialSpringVelocity:0.6
            options:0
            animations:^{
                panel.transform = CGAffineTransformConcat(
                    CGAffineTransformMakeScale(0.85, 0.85),
                    CGAffineTransformMakeTranslation(0, -8));
            } completion:nil];
    }
    ((void (*)(id, SEL, CGFloat))WCDOriginalMenuSetAlpha)(self, selector, alpha);
}

static void WCDStyleMenuPanel(UIView *panel) {
    if (panel.bounds.size.width < 50 || panel.bounds.size.height < 50) return;
    WCDAnimateMenuOpen(panel);
    panel.backgroundColor = UIColor.clearColor;
    panel.layer.backgroundColor = UIColor.clearColor.CGColor;
    int budget = 400;
    WCDClearMenuBackgrounds(panel, panel, &budget);

    // fix66: debug 1797150803 shows the panel already contains WeChat's
    // own WCGlassEffectView (333x94 inside a 333x110 panel; the extra
    // 16pt is spacing toward the selected message). Use that view as
    // the glass: swap its dark effect for native liquid glass. Exact
    // original size/position, no overlay, renders with the menu.
    UIView *nativeGlass = nil;
    UIView *items = nil;
    for (UIView *sub in panel.subviews) {
        NSString *name = NSStringFromClass(sub.class);
        if ([name isEqualToString:@"WCGlassEffectView"]) nativeGlass = sub;
        if ([name isEqualToString:@"MMMenuItemsScrollView"]) items = sub;
    }
    CGFloat radius = panel.layer.cornerRadius > 1 ? panel.layer.cornerRadius : 28;
    if (nativeGlass && [nativeGlass isKindOfClass:UIVisualEffectView.class]) {
        // fix78: back to the fix65 layering that actually rendered
        // glass (his delay video): our glass under the native view,
        // native effect untouched. Only fix its two faults: frame
        // matches the native plate (333x94, not full panel) and no
        // delayed restyle.
        CGFloat nativeRadius = nativeGlass.layer.cornerRadius > 1
            ? nativeGlass.layer.cornerRadius : radius;
        WCDFauxGlassView *owned = WCDOwnedGlass(panel);
        if (!owned) {
            WCDForceBlurNextGlass = YES;
            owned = [[WCDFauxGlassView alloc] initWithFrame:nativeGlass.frame];
            [panel insertSubview:owned belowSubview:nativeGlass];
        }
        if (!CGRectEqualToRect(owned.frame, nativeGlass.frame)) {
            owned.frame = nativeGlass.frame;
        }
        if (owned.glassCornerRadius != nativeRadius) {
            owned.glassCornerRadius = nativeRadius;
            [owned setNeedsLayout];
        }
        owned.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        owned.strongBorder = NO;
        owned.hideBorder = YES;
        owned.tintOverlay.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            return tc.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithWhite:0.05 alpha:0.05]
                : [UIColor colorWithWhite:1.0 alpha:0.42];
        }];
        [owned setNeedsLayout];
        [owned layoutIfNeeded];
        if ([nativeGlass isKindOfClass:UIVisualEffectView.class] &&
            ((UIVisualEffectView *)nativeGlass).effect) {
            ((UIVisualEffectView *)nativeGlass).effect = nil;
        }
        // fix83: tint glass is in tree but invisible (debug
        // 1797155132), so native view's backdrop layer still covers
        // it. Move items to panel, hide native view whole.
        UIView *scroll = nil;
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:nativeGlass];
        while (stack.count && !scroll) {
            UIView *current = stack.lastObject;
            [stack removeLastObject];
            for (UIView *sub in current.subviews) {
                if ([NSStringFromClass(sub.class) isEqualToString:@"MMMenuItemsScrollView"]) {
                    scroll = sub;
                    break;
                }
                [stack addObject:sub];
            }
        }
        if (scroll) {
            if (scroll.superview != panel) [panel addSubview:scroll];
            scroll.frame = nativeGlass.frame;
            scroll.backgroundColor = UIColor.clearColor;
            [panel bringSubviewToFront:scroll];
            nativeGlass.hidden = YES;
        }
        // fix80: panel has 2 sublayers; a full-size shape/gradient
        // layer may be the black plate above our glass. Log + hide it.
        for (CALayer *sublayer in panel.layer.sublayers) {
            id delegate = sublayer.delegate;
            if (delegate == owned || delegate == nativeGlass) continue;
            if (([sublayer isKindOfClass:CAShapeLayer.class] ||
                 [sublayer isKindOfClass:CAGradientLayer.class]) &&
                sublayer.bounds.size.width >= panel.bounds.size.width * 0.9) {
                sublayer.hidden = YES;
            }
        }
        panel.clipsToBounds = NO;
        return;
    }

    // Fallback: no native glass view, size our glass to the items area.
    CGRect glassFrame = items ? items.frame : panel.bounds;
    WCDFauxGlassView *glass = WCDOwnedGlass(panel);
    if (!glass) {
        WCDForceBlurNextGlass = YES;
        glass = [[WCDFauxGlassView alloc] initWithFrame:glassFrame];
        [panel insertSubview:glass atIndex:0];
    }
    if (!CGRectEqualToRect(glass.frame, glassFrame)) glass.frame = glassFrame;
    if (glass.glassCornerRadius != radius) {
        glass.glassCornerRadius = radius;
        [glass setNeedsLayout];
    }
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    panel.clipsToBounds = YES;
    panel.layer.cornerCurve = kCACornerCurveContinuous;
    [panel sendSubviewToBack:glass];
    if (items) [panel bringSubviewToFront:items];
}

static void WCDHookMenuLayout(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalMenuLayout)(self, selector);
    UIView *panel = (UIView *)self;
    WCDStyleMenuPanel(panel);
}

static void WCDHookMenuDidMove(id self, SEL selector) {
    ((void (*)(id, SEL))WCDOriginalMenuDidMove)(self, selector);
    UIView *panel = (UIView *)self;
    if (!panel.window) {
        // fix100: panel is reused; reset so every long-press animates.
        objc_setAssociatedObject(panel, &WCDMenuAnimatedKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(panel, &WCDMenuClosingKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        panel.alpha = 1;
        panel.transform = CGAffineTransformIdentity;
        return;
    }
    WCDStyleMenuPanel(panel);
    __weak UIView *weakPanel = panel;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongPanel = weakPanel;
        if (strongPanel.window) WCDStyleMenuPanel(strongPanel);
    });
}

static void WCDHookYYAsyncSetHidden(id self, SEL selector, BOOL hidden) {
    if (!hidden) {
        UIView *view = (UIView *)self;
        UIView *parent = view.superview;
        if (parent) {
            UIView *first = nil;
            for (UIView *sub in parent.subviews) {
                if ([NSStringFromClass(sub.class) rangeOfString:@"YYAsyncImageView"].location != NSNotFound) {
                    first = sub;
                    break;
                }
            }
            if (first && first != view && CGRectEqualToRect(view.frame, first.frame)) {
                id contents = view.layer.contents;
                if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) {
                    CGImageRef cg = (__bridge CGImageRef)contents;
                    size_t w = CGImageGetWidth(cg);
                    if (w == 171 || w == 173) hidden = YES;
                }
            }
        }
    }
    ((void (*)(id, SEL, BOOL))WCDOriginalYYAsyncSetHidden)(self, selector, hidden);
}


static unsigned WCDInstallMenuGlassHooks(void) {
    unsigned installed = 0;
    Class menuPanel = NSClassFromString(@"MMMenuContentView");
    if (menuPanel) {
        installed += WCDInstallMethod(menuPanel, @selector(layoutSubviews),
                                      (IMP)WCDHookMenuLayout, &WCDOriginalMenuLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(menuPanel, @selector(didMoveToWindow),
                                      (IMP)WCDHookMenuDidMove, &WCDOriginalMenuDidMove,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(menuPanel, @selector(setAlpha:),
                                      (IMP)WCDHookMenuSetAlpha, &WCDOriginalMenuSetAlpha,
                                      @encode(void), 3, @encode(CGFloat));
        installed += WCDInstallMethod(menuPanel, @selector(removeFromSuperview),
                                      (IMP)WCDHookMenuRemove, &WCDOriginalMenuRemove,
                                      @encode(void), 2, NULL);
    }
    Class payCell = NSClassFromString(@"WCPayC2CMessageCellView");
    if (payCell) {
        installed += WCDInstallMethod(payCell, @selector(layoutSubviews),
                                      (IMP)WCDHookPayCellLayout, &WCDOriginalPayCellLayout,
                                      @encode(void), 2, NULL);
    }
    Class yyAsync = NSClassFromString(@"YYAsyncImageView");
    if (yyAsync) {
        installed += WCDInstallMethod(yyAsync, @selector(setHidden:),
                                      (IMP)WCDHookYYAsyncSetHidden, &WCDOriginalYYAsyncSetHidden,
                                      @encode(void), 3, @encode(BOOL));
    }
    return installed;
}

#pragma mark - Hook Installation

static unsigned WCDInstallVisualSwitchHooks(void) {
    unsigned installed = 0;
    Class uiConfig = NSClassFromString(@"WCUIConfig");
    if (uiConfig) {
        Class uiConfigMeta = object_getClass(uiConfig);
        // fix13: redesign ON everywhere again (chat included) — the bubbles
        // are now substituted inside DuoStyle itself (see bubble hooks below),
        // so the chat page no longer needs classic mode for blue bubbles.
        installed += WCDInstallMethod(uiConfigMeta, sel_registerName("isLiquidGlassRedesignEnabled"),
                                      (IMP)WCDHookReturnYES, &WCDOriginalLiquidGlassEnabled,
                                      @encode(BOOL), 2, NULL);
        installed += WCDInstallMethod(uiConfigMeta, sel_registerName("isLargeNavigationItem"),
                                      (IMP)WCDHookReturnYES, &WCDOriginalLargeNavigationItem,
                                      @encode(BOOL), 2, NULL);
        if (!WCDIsBelowIOS26()) {
            installed += WCDInstallMethod(uiConfigMeta, sel_registerName("isCustomTabBarEnabled"),
                                          (IMP)WCDHookReturnYES, &WCDOriginalCustomTabBarEnabled,
                                          @encode(BOOL), 2, NULL);
        }
    }
    // fix13: redesign ON everywhere again (see above).
    Class glassState = NSClassFromString(@"WCLiquidGlassRedesignState");
    if (glassState) {
        installed += WCDInstallMethod(glassState, sel_registerName("enabled"),
                                      (IMP)WCDHookReturnYES, &WCDOriginalLiquidGlassStateEnabled,
                                      @encode(BOOL), 2, NULL);
    }
    Class ftsSearchMgr = NSClassFromString(@"FTSWebSearchMgr");
    if (ftsSearchMgr) {
        installed += WCDInstallMethod(object_getClass(ftsSearchMgr), sel_registerName("isDuoNewStyleEnabled"),
                                      (IMP)WCDHookReturnYES, &WCDOriginalFTSDuoNewStyleEnabled,
                                      @encode(BOOL), 2, NULL);
    }
    Class mainFrameVC = NSClassFromString(@"NewMainFrameViewController");
    if (mainFrameVC) {
        installed += WCDInstallMethod(mainFrameVC, sel_registerName("usesContactListSearchBarStyle"),
                                      (IMP)WCDHookUsesContactListSearchBarStyle, &WCDOriginalUsesContactListSearchBarStyle,
                                      @encode(BOOL), 2, NULL);
    }
    return installed;
}

static unsigned WCDInstallSoftEdgeHooks(void) {
    if (!WCDIsBelowIOS26()) return 0;
    unsigned installed = 0;
    WCDSoftEdgeViewClass = NSClassFromString(@"MMNavigationBarSoftEdgeEffectView");
    if (!WCDSoftEdgeViewClass) return 0;
    WCDBackdropLayerSelector = sel_registerName("backdropLayer");
    installed += WCDInstallMethod(WCDSoftEdgeViewClass, @selector(initWithFrame:),
                                  (IMP)WCDHookSoftEdgeInitWithFrame, &WCDOriginalSoftEdgeInit,
                                  @encode(id), 3, @encode(CGRect));
    installed += WCDInstallMethod(WCDSoftEdgeViewClass, @selector(layoutSubviews),
                                  (IMP)WCDHookSoftEdgeLayoutSubviews, &WCDOriginalSoftEdgeLayout,
                                  @encode(void), 2, NULL);
    installed += WCDInstallMethod(WCDSoftEdgeViewClass, sel_registerName("refreshBlurEffect"),
                                  (IMP)WCDHookSoftEdgeRefreshBlur, &WCDOriginalSoftEdgeRefresh,
                                  @encode(void), 2, NULL);
    return installed;
}

static unsigned WCDInstallLowIOSGlassHooks(void) {
    unsigned installed = 0;

    // Cross-version UI hooks (iOS 26+ uses native UIGlassEffect, iOS < 26 uses faux glass)
    WCDBarItemCustomViewClass = NSClassFromString(@"MMBarItemCustomView");
    if (WCDBarItemCustomViewClass) {
        installed += WCDInstallMethod(WCDBarItemCustomViewClass, @selector(intrinsicContentSize),
                                      (IMP)WCDHookBarItemIntrinsicContentSize, &WCDOriginalBarItemIntrinsicSize,
                                      @encode(CGSize), 2, NULL);
        installed += WCDInstallMethod(WCDBarItemCustomViewClass, @selector(sizeThatFits:),
                                      (IMP)WCDHookBarItemSizeThatFits, &WCDOriginalBarItemSizeThatFits,
                                      @encode(CGSize), 3, @encode(CGSize));
        installed += WCDInstallMethod(WCDBarItemCustomViewClass, @selector(layoutSubviews),
                                      (IMP)WCDHookBarItemLayoutSubviews, &WCDOriginalBarItemLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(WCDBarItemCustomViewClass, @selector(didMoveToSuperview),
                                      (IMP)WCDHookBarItemDidMoveToSuperview, &WCDOriginalBarItemDidMove,
                                      @encode(void), 2, NULL);
    }
    WCDRightTopMenuBtnClass = NSClassFromString(@"NewMainFrameRightTopMenuBtn");
    if (WCDRightTopMenuBtnClass) {
        installed += WCDInstallMethod(WCDRightTopMenuBtnClass, @selector(layoutSubviews),
                                      (IMP)WCDHookRightTopMenuLayout, &WCDOriginalRightTopMenuLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(WCDRightTopMenuBtnClass, @selector(didMoveToSuperview),
                                      (IMP)WCDHookRightTopMenuDidMove, &WCDOriginalRightTopMenuDidMove,
                                      @encode(void), 2, NULL);
    }
    WCDInputToolViewBarClass = NSClassFromString(@"InputToolViewBar");
    if (WCDInputToolViewBarClass) {
        installed += WCDInstallMethod(WCDInputToolViewBarClass, @selector(layoutSubviews),
                                      (IMP)WCDHookInputToolBarLayoutSubviews, &WCDOriginalInputToolBarLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(WCDInputToolViewBarClass, @selector(addSubview:),
                                      (IMP)WCDHookInputToolBarAddSubview, &WCDOriginalInputToolBarAddSubview,
                                      @encode(void), 3, @encode(id));
        installed += WCDInstallMethod(UIButton.class, @selector(setFrame:),
                                      (IMP)WCDHookUIButtonSetFrame, &WCDOriginalUIButtonSetFrame,
                                      @encode(void), 3, @encode(CGRect));
    }
    WCDInputToolViewClass = NSClassFromString(@"MMInputToolView");
    if (WCDInputToolViewClass) {
        installed += WCDInstallMethod(WCDInputToolViewClass, sel_registerName("growTextView:layoutDictationIconView:"),
                                      (IMP)WCDHookLayoutDictationIcon, &WCDOriginalLayoutDictationIcon,
                                      @encode(void), 4, NULL);
    }
    WCDDictationIconClass = NSClassFromString(@"MMGrowDictationIconView");
    if (WCDDictationIconClass) {
        installed += WCDInstallMethod(WCDDictationIconClass, @selector(setFrame:),
                                      (IMP)WCDHookDictationSetFrame, &WCDOriginalDictationSetFrame,
                                      @encode(void), 3, @encode(CGRect));
    }
    WCDSearchBarClass = NSClassFromString(@"WCSearchBar");
    if (WCDSearchBarClass) {
        installed += WCDInstallMethod(WCDSearchBarClass, @selector(layoutSubviews),
                                      (IMP)WCDHookSearchBarLayoutSubviews, &WCDOriginalSearchBarLayout,
                                      @encode(void), 2, NULL);
    }
    Class addFriendVC = NSClassFromString(@"AddFriendEntryViewController");
    if (addFriendVC) {
        installed += WCDInstallMethod(addFriendVC, sel_registerName("layoutDuoAdaptation"),
                                      (IMP)WCDHookAddFriendUpdateSearchBar, &WCDOriginalAddFriendUpdateSearchBar,
                                      @encode(void), 2, NULL);
    }
    if (addFriendVC) {
        installed += WCDInstallMethod(addFriendVC, sel_registerName("shouldSyncBackgroundColorToExtendedContentView"),
                                      (IMP)WCDHookReturnYES, &WCDOriginalAddFriendSyncBackground,
                                      @encode(BOOL), 2, NULL);
    }
    struct { NSString *name; IMP replacement; IMP *original; } layoutHooks[] = {
        {@"WCWebSearchBar", (IMP)WCDHookWebSearchBarLayout, &WCDOriginalWebSearchBarLayout},
        {@"MMUISearchBar", (IMP)WCDHookLegacySearchBarLayout, &WCDOriginalLegacySearchBarLayout},
        {@"ContactsImportTableViewCell", (IMP)WCDHookContactsImportCellLayout, &WCDOriginalContactsImportCellLayout},
    };
    for (NSUInteger index = 0; index < sizeof(layoutHooks) / sizeof(layoutHooks[0]); index++) {
        installed += WCDInstallMethod(NSClassFromString(layoutHooks[index].name), @selector(layoutSubviews),
                                      layoutHooks[index].replacement, layoutHooks[index].original,
                                      @encode(void), 2, NULL);
    }
    installed += WCDInstallMethod(NSClassFromString(@"WCWebSearchBar"),
                                  sel_registerName("duoCardCapsuleStyleEnabled"),
                                  (IMP)WCDHookWebSearchCapsuleEnabled, &WCDOriginalWebSearchCapsuleEnabled,
                                  @encode(BOOL), 2, NULL);
    installed += WCDInstallMethod(WCDSearchBarClass, sel_registerName("setLeftBarButtonItem:"),
                                  (IMP)WCDHookSearchLeftItem, &WCDOriginalSearchLeftItem,
                                  @encode(void), 3, @encode(id));
    installed += WCDInstallMethod(NSClassFromString(@"WCSearchViewController"), @selector(viewDidLayoutSubviews),
                                  (IMP)WCDHookSearchScreenLayout, &WCDOriginalSearchScreenLayout,
                                  @encode(void), 2, NULL);
    installed += WCDInstallMethod(NSClassFromString(@"VerticalWebSearch"), sel_registerName("associateSearchBarWith:"),
                                  (IMP)WCDHookBrandSearchHeader, &WCDOriginalBrandSearchHeader,
                                  @encode(id), 3, @encode(id));
    installed += WCDInstallMethod(WCDSearchBarClass, sel_registerName("searchBoxGlassProgressValue"),
                                  (IMP)WCDHookSearchBackdropProgress, &WCDOriginalSearchBackdropProgress,
                                  @encode(CGFloat), 2, NULL);
    installed += WCDInstallMethod(addFriendVC, sel_registerName("redesignListBackgroundColor"),
                                  (IMP)WCDHookAddFriendListColor, &WCDOriginalAddFriendListColor,
                                  @encode(id), 2, NULL);
    installed += WCDInstallMethod(addFriendVC, sel_registerName("navigationBarBackgroundColor"),
                                  (IMP)WCDHookAddFriendNavigationColor, &WCDOriginalAddFriendNavigationColor,
                                  @encode(id), 2, NULL);
    installed += WCDInstallMethod(UIView.class, @selector(forwardingTargetForSelector:),
                                  (IMP)WCDHookUIViewForwardingTarget, &WCDOriginalUIViewForwardingTarget,
                                  @encode(id), 3, @encode(SEL));

    if (!WCDIsBelowIOS26()) {
        installed += WCDInstallMethod(NSClassFromString(@"WCGlassEffectView"), @selector(layoutSubviews),
                                      (IMP)WCDHookNativeGlassLayout, &WCDOriginalNativeGlassLayout,
                                      @encode(void), 2, NULL);
        return installed;
    }

    Class sidebarHelper = object_getClass(NSClassFromString(@"ChatBotTransitionAnimatorHelper"));
    SEL snapshot = sel_registerName("buildFakeSnapshotImageWithContent:navBarSnapshot:navBarFrame:tabBarSnapshot:pageWidth:pageHeight:");
    Method snapshotMethod = class_getInstanceMethod(sidebarHelper, snapshot);
    if (WCDMethodMatches(snapshotMethod, @encode(id), 8, NULL)) {
        const char *types[] = {@encode(id), @encode(id), @encode(CGRect), @encode(id), @encode(CGFloat), @encode(CGFloat)};
        BOOL matches = YES;
        for (unsigned index = 0; index < sizeof(types) / sizeof(types[0]); index++) {
            char actual[128];
            method_getArgumentType(snapshotMethod, index + 2, actual, sizeof(actual));
            if (strcmp(actual, types[index])) matches = NO;
        }
        if (matches) {
            installed += WCDInstallMethod(sidebarHelper, snapshot, (IMP)WCDHookSidebarSnapshot,
                                          &WCDOriginalSidebarSnapshot, @encode(id), 8, NULL);
        }
    }
    if (WCDOriginalSidebarSnapshot) {
        installed += WCDInstallMethod(NSClassFromString(@"ChatBotPushAnimator"), @selector(animateTransition:),
                                      (IMP)WCDHookSidebarPush, &WCDOriginalSidebarPush,
                                      @encode(void), 3, @encode(id));
    }

    Class miniTaskUtil = object_getClass(NSClassFromString(@"MiniTaskUIUtil"));
    SEL combine = sel_registerName("combineViewSnapshotImage:withTabBarSnapshot:withAutoGenFakeNavBar:canvasSize:");
    Method combineMethod = class_getInstanceMethod(miniTaskUtil, combine);
    if (WCDMethodMatches(combineMethod, @encode(id), 6, NULL)) {
        const char *types[] = {@encode(id), @encode(id), @encode(BOOL), @encode(CGSize)};
        BOOL matches = YES;
        for (unsigned index = 0; index < sizeof(types) / sizeof(types[0]); index++) {
            char actual[128];
            method_getArgumentType(combineMethod, index + 2, actual, sizeof(actual));
            if (strcmp(actual, types[index])) matches = NO;
        }
        if (matches) {
            installed += WCDInstallMethod(miniTaskUtil, combine, (IMP)WCDHookMiniTaskSnapshot,
                                          &WCDOriginalMiniTaskSnapshot, @encode(id), 6, NULL);
        }
    }
    if (WCDOriginalMiniTaskSnapshot) {
        installed += WCDInstallMethod(NSClassFromString(@"MiniTaskListVCPushAnimiatedTransitioning"),
                                      @selector(animateTransition:), (IMP)WCDHookMiniTaskPush,
                                      &WCDOriginalMiniTaskPush, @encode(void), 3, @encode(id));
    }

    // iOS < 26 fallback glass surfaces
    WCDFallbackContainerClass = NSClassFromString(@"WCGlassEffectFallbackContainerView");
    if (WCDFallbackContainerClass) {
        WCDContentViewsSelector = sel_registerName("contentViews");
        installed += WCDInstallMethod(WCDFallbackContainerClass, @selector(layoutSubviews),
                                      (IMP)WCDHookFallbackLayoutSubviews, &WCDOriginalFallbackLayout,
                                      @encode(void), 2, NULL);
    }

    SEL factorySel = sel_registerName("glassEffectViewWithContentView:style:cornerRadius:tintColor:interactive:");
    installed += WCDInstallMethod(object_getClass(UIView.class), factorySel,
                                  (IMP)WCDHookGlassEffectFactory, &WCDOriginalGlassFactory,
                                  @encode(id), 7, NULL);

    WCDTabBarClass = NSClassFromString(@"MMTabBar");
    if (WCDTabBarClass) {
        installed += WCDInstallMethod(WCDTabBarClass, @selector(layoutSubviews),
                                      (IMP)WCDHookTabBarLayoutSubviews, &WCDOriginalTabBarLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(WCDTabBarClass, @selector(setSelectedItem:),
                                      (IMP)WCDHookTabBarSetSelectedItem, &WCDOriginalTabBarSetSelectedItem,
                                      @encode(void), 3, @encode(id));
    }

    WCDBizGlassViewClass = NSClassFromString(@"BizLiquidGlassBGView");
    if (WCDBizGlassViewClass) {
        WCDBizGlassEffectViewSelector = sel_registerName("effectView");
        installed += WCDInstallMethod(WCDBizGlassViewClass, @selector(init),
                                      (IMP)WCDHookBizGlassInit, &WCDOriginalBizGlassInit,
                                      @encode(id), 2, NULL);
        installed += WCDInstallMethod(WCDBizGlassViewClass, @selector(layoutSubviews),
                                      (IMP)WCDHookBizGlassLayout, &WCDOriginalBizGlassLayout,
                                      @encode(void), 2, NULL);
        installed += WCDInstallMethod(WCDBizGlassViewClass, @selector(setFrame:),
                                      (IMP)WCDHookBizGlassSetFrame, &WCDOriginalBizGlassSetFrame,
                                      @encode(void), 3, @encode(CGRect));
    }

    return installed;
}

static unsigned WCDInstallLayoutHooks(void) {
    if (!WCDIsBelowIOS26()) return 0;
    unsigned installed = 0;
    WCDUiUtil = NSClassFromString(@"UiUtil");
    if (WCDUiUtil) {
        WCDHasMainWindow = WCDMethodMatches(class_getClassMethod(WCDUiUtil, sel_registerName("mainWindow")),
                                            @encode(id), 2, NULL);
        installed += WCDInstallMethod(object_getClass(WCDUiUtil), sel_registerName("statusBarHeight:"),
                                      (IMP)WCDStatusHeight, &WCDOriginalStatus,
                                      @encode(CGFloat), 3, @encode(NSInteger));
    }
    Class base = NSClassFromString(@"MMUIViewController");
    if (base) {
        struct { const char *name; IMP replacement; IMP *original; } hooks[] = {
            {"getContentViewY", (IMP)WCDContentHeight, &WCDOriginalContent},
            {"getSafeTopInset", (IMP)WCDSafeTopHeight, &WCDOriginalSafeTop},
            {"getContentViewYforTranslucentNaviBar", (IMP)WCDTranslucentHeight, &WCDOriginalTranslucent},
            {"statusBarHeight", (IMP)WCDPageStatusHeight, &WCDOriginalPageStatus},
        };
        for (unsigned i = 0; i < sizeof(hooks) / sizeof(hooks[0]); i++) {
            installed += WCDInstallMethod(base, sel_registerName(hooks[i].name), hooks[i].replacement,
                                          hooks[i].original, @encode(CGFloat), 2, NULL);
        }
    }
    return installed;
}

#pragma mark - Media Group Stacking (fix63)

// fix63: auto image stacking （自动堆叠） built in. WeChat gates the
// folded multi-image card behind the experiment key
// clicfg_msg_media_group_enabled=2; the grayscale has not reached this
// account, so plugin switches did nothing. The experiment cache lives
// in Library/WechatPrivate/<account>/mmexpt/ as two protobuf containers
// (exptappkey.cache: key -> exptId, exptappitem.cache: exptId ->
// MMExptItem with exptArgs in field 6). Format reference:
// huami1314/WCLab (GPL-3.0); this is an original minimal implementation
// for the single stacking key. Runs in the constructor, before WeChat
// reads the cache; re-applied every launch, so a later sync overwrite
// heals itself next launch. Any parse failure aborts with no write.
// Originals are backed up once under Documents/WCDuoStyleExptBackup/.

static BOOL WCDStackReadVarint(const uint8_t *b, NSUInteger len, NSUInteger *off, uint64_t *out) {
    uint64_t value = 0;
    int shift = 0;
    while (*off < len) {
        uint8_t byte = b[(*off)++];
        value |= (uint64_t)(byte & 0x7F) << shift;
        if ((byte & 0x80) == 0) { *out = value; return YES; }
        shift += 7;
        if (shift > 63) return NO;
    }
    return NO;
}

static void WCDStackAppendVarint(NSMutableData *out, uint64_t value) {
    uint8_t buf[10];
    NSUInteger n = 0;
    do {
        uint8_t byte = (uint8_t)(value & 0x7F);
        value >>= 7;
        if (value) byte |= 0x80;
        buf[n++] = byte;
    } while (value);
    [out appendBytes:buf length:n];
}

static void WCDStackAppendBare(NSMutableData *out, NSData *payload) {
    WCDStackAppendVarint(out, (uint64_t)payload.length);
    [out appendData:payload];
}

static void WCDStackAppendField(NSMutableData *out, uint32_t field, uint64_t value) {
    WCDStackAppendVarint(out, ((uint64_t)field << 3) | 0);
    WCDStackAppendVarint(out, value);
}

static void WCDStackAppendBytesField(NSMutableData *out, uint32_t field, NSData *payload) {
    WCDStackAppendVarint(out, ((uint64_t)field << 3) | 2);
    WCDStackAppendBare(out, payload);
}

static BOOL WCDStackParsePairs(const uint8_t *b, NSUInteger len, NSUInteger off,
                               NSMutableArray<NSData *> *keys, NSMutableArray<NSData *> *values) {
    NSUInteger count = 0;
    while (off < len) {
        for (int side = 0; side < 2; side++) {
            uint64_t size = 0;
            if (!WCDStackReadVarint(b, len, &off, &size)) return NO;
            if (size > len || off + (NSUInteger)size > len) return NO;
            NSData *element = [NSData dataWithBytes:(b + off) length:(NSUInteger)size];
            if (side == 0) [keys addObject:element]; else [values addObject:element];
            off += (NSUInteger)size;
        }
        if (++count > 500000) return NO;
    }
    return off == len;
}

static BOOL WCDStackParseContainer(NSData *data, NSMutableArray<NSData *> *keys,
                                   NSMutableArray<NSData *> *values, BOOL *hasHeader) {
    if (!data || data.length > 64 * 1024 * 1024) return NO;
    *hasHeader = NO;
    if (data.length == 0) { *hasHeader = YES; return YES; }
    const uint8_t *b = (const uint8_t *)data.bytes;
    NSUInteger off = 0;
    uint64_t header = 0;
    NSMutableArray<NSData *> *ks = [NSMutableArray array];
    NSMutableArray<NSData *> *vs = [NSMutableArray array];
    if (WCDStackReadVarint(b, data.length, &off, &header) &&
        WCDStackParsePairs(b, data.length, off, ks, vs)) {
        *hasHeader = YES;
        [keys addObjectsFromArray:ks];
        [values addObjectsFromArray:vs];
        return YES;
    }
    [ks removeAllObjects];
    [vs removeAllObjects];
    if (WCDStackParsePairs(b, data.length, 0, ks, vs)) {
        [keys addObjectsFromArray:ks];
        [values addObjectsFromArray:vs];
        return YES;
    }
    return NO;
}

static NSData *WCDStackEncodeContainer(NSArray<NSData *> *keys, NSArray<NSData *> *values, BOOL hasHeader) {
    NSMutableData *body = [NSMutableData data];
    NSUInteger n = MIN(keys.count, values.count);
    for (NSUInteger i = 0; i < n; i++) {
        WCDStackAppendBare(body, keys[i]);
        WCDStackAppendBare(body, values[i]);
    }
    if (!hasHeader) return body;
    NSMutableData *out = [NSMutableData dataWithCapacity:body.length + 10];
    WCDStackAppendVarint(out, (uint64_t)body.length);
    [out appendData:body];
    return out;
}

// Walk an MMExptItem protobuf; report exptId (field 1) and endTimeSec
// (field 5). Returns NO on any structural surprise.
static BOOL WCDStackItemInfo(NSData *item, uint32_t *outId, uint64_t *outEnd) {
    const uint8_t *b = (const uint8_t *)item.bytes;
    NSUInteger len = item.length, off = 0;
    uint32_t exptId = 0;
    uint64_t end = 0;
    BOOL sawId = NO;
    while (off < len) {
        uint64_t tag = 0;
        if (!WCDStackReadVarint(b, len, &off, &tag)) return NO;
        uint32_t field = (uint32_t)(tag >> 3), wire = (uint32_t)(tag & 7);
        if (wire == 0) {
            uint64_t v = 0;
            if (!WCDStackReadVarint(b, len, &off, &v)) return NO;
            if (field == 1) { exptId = (uint32_t)v; sawId = YES; }
            else if (field == 5) { end = v; }
        } else if (wire == 2) {
            uint64_t size = 0;
            if (!WCDStackReadVarint(b, len, &off, &size)) return NO;
            if (size > len || off + (NSUInteger)size > len) return NO;
            off += (NSUInteger)size;
        } else if (wire == 5) {
            if (off + 4 > len) return NO;
            off += 4;
        } else if (wire == 1) {
            if (off + 8 > len) return NO;
            off += 8;
        } else {
            return NO;
        }
    }
    if (outId) *outId = exptId;
    if (outEnd) *outEnd = end;
    return sawId;
}

static NSDictionary<NSString *, NSString *> *WCDStackItemArgs(NSData *item) {
    const uint8_t *b = (const uint8_t *)item.bytes;
    NSUInteger len = item.length, off = 0;
    while (off < len) {
        uint64_t tag = 0;
        if (!WCDStackReadVarint(b, len, &off, &tag)) return @{};
        uint32_t field = (uint32_t)(tag >> 3), wire = (uint32_t)(tag & 7);
        if (wire == 0) {
            uint64_t v = 0;
            if (!WCDStackReadVarint(b, len, &off, &v)) return @{};
        } else if (wire == 2) {
            uint64_t size = 0;
            if (!WCDStackReadVarint(b, len, &off, &size)) return @{};
            if (size > len || off + (NSUInteger)size > len) return @{};
            if (field == 6) {
                NSMutableArray<NSData *> *ks = [NSMutableArray array];
                NSMutableArray<NSData *> *vs = [NSMutableArray array];
                if (!WCDStackParsePairs(b + off, (NSUInteger)size, 0, ks, vs)) {
                    [ks removeAllObjects];
                    [vs removeAllObjects];
                    NSUInteger inner = 0;
                    uint64_t header = 0;
                    if (!WCDStackReadVarint(b + off, (NSUInteger)size, &inner, &header) ||
                        !WCDStackParsePairs(b + off, (NSUInteger)size, inner, ks, vs)) {
                        return @{};
                    }
                }
                NSMutableDictionary<NSString *, NSString *> *dict = [NSMutableDictionary dictionary];
                for (NSUInteger i = 0; i < ks.count; i++) {
                    NSString *k = [[NSString alloc] initWithData:ks[i] encoding:NSUTF8StringEncoding];
                    NSString *v = [[NSString alloc] initWithData:vs[i] encoding:NSUTF8StringEncoding];
                    if (k) dict[k] = v ?: @"";
                }
                return dict;
            }
            off += (NSUInteger)size;
        } else if (wire == 5) {
            if (off + 4 > len) return @{};
            off += 4;
        } else if (wire == 1) {
            if (off + 8 > len) return @{};
        } else {
            return @{};
        }
    }
    return @{};
}

// Set one key inside an item's exptArgs (field 6), preserving every
// other field and sibling key. resetTimes zeroes start/end (fields
// 4/5) so an expired experiment becomes usable; donor items keep theirs.
static NSData *WCDStackPatchItem(NSData *item, NSString *key, NSString *value, BOOL resetTimes) {
    const uint8_t *b = (const uint8_t *)item.bytes;
    NSUInteger len = item.length, off = 0;
    NSMutableData *rebuilt = [NSMutableData dataWithCapacity:len + 64];
    NSData *keyBytes = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSData *valBytes = [value dataUsingEncoding:NSUTF8StringEncoding];
    BOOL sawArgs = NO;
    while (off < len) {
        NSUInteger fieldStart = off;
        uint64_t tag = 0;
        if (!WCDStackReadVarint(b, len, &off, &tag)) return nil;
        uint32_t field = (uint32_t)(tag >> 3), wire = (uint32_t)(tag & 7);
        if (wire == 0) {
            uint64_t v = 0;
            if (!WCDStackReadVarint(b, len, &off, &v)) return nil;
            if (resetTimes && (field == 4 || field == 5)) {
                WCDStackAppendField(rebuilt, field, 0);
            } else {
                [rebuilt appendBytes:(b + fieldStart) length:(off - fieldStart)];
            }
        } else if (wire == 2) {
            uint64_t size = 0;
            if (!WCDStackReadVarint(b, len, &off, &size)) return nil;
            if (size > len || off + (NSUInteger)size > len) return nil;
            NSData *payload = [NSData dataWithBytes:(b + off) length:(NSUInteger)size];
            off += (NSUInteger)size;
            if (field != 6) {
                [rebuilt appendBytes:(b + fieldStart) length:(off - fieldStart)];
                continue;
            }
            sawArgs = YES;
            NSMutableArray<NSData *> *ks = [NSMutableArray array];
            NSMutableArray<NSData *> *vs = [NSMutableArray array];
            BOOL innerHeader = NO;
            if (!WCDStackParsePairs((const uint8_t *)payload.bytes, payload.length, 0, ks, vs)) {
                [ks removeAllObjects];
                [vs removeAllObjects];
                NSUInteger inner = 0;
                uint64_t header = 0;
                if (WCDStackReadVarint((const uint8_t *)payload.bytes, payload.length, &inner, &header) &&
                    WCDStackParsePairs((const uint8_t *)payload.bytes, payload.length, inner, ks, vs)) {
                    innerHeader = YES;
                } else {
                    return nil;
                }
            }
            BOOL found = NO;
            for (NSUInteger i = 0; i < ks.count; i++) {
                if ([ks[i] isEqualToData:keyBytes]) { vs[i] = valBytes; found = YES; }
            }
            if (!found) { [ks addObject:keyBytes]; [vs addObject:valBytes]; }
            WCDStackAppendBytesField(rebuilt, 6, WCDStackEncodeContainer(ks, vs, innerHeader));
        } else if (wire == 5) {
            if (off + 4 > len) return nil;
            off += 4;
            [rebuilt appendBytes:(b + fieldStart) length:(off - fieldStart)];
        } else if (wire == 1) {
            if (off + 8 > len) return nil;
            off += 8;
            [rebuilt appendBytes:(b + fieldStart) length:(off - fieldStart)];
        } else {
            return nil;
        }
    }
    if (!sawArgs) {
        NSMutableData *args = [NSMutableData data];
        WCDStackAppendBare(args, keyBytes);
        WCDStackAppendBare(args, valBytes);
        WCDStackAppendBytesField(rebuilt, 6, args);
    }
    return rebuilt;
}

static NSData *WCDStackSyntheticItem(uint32_t exptId, NSString *key, NSString *value) {
    NSMutableData *args = [NSMutableData data];
    WCDStackAppendBare(args, [key dataUsingEncoding:NSUTF8StringEncoding]);
    WCDStackAppendBare(args, [value dataUsingEncoding:NSUTF8StringEncoding]);
    NSMutableData *item = [NSMutableData data];
    WCDStackAppendField(item, 1, exptId);
    WCDStackAppendField(item, 2, 0);
    WCDStackAppendField(item, 3, 0);
    WCDStackAppendField(item, 4, 0);
    WCDStackAppendField(item, 5, 0);
    WCDStackAppendBytesField(item, 6, args);
    WCDStackAppendField(item, 7, 0);
    WCDStackAppendField(item, 8, 0);
    WCDStackAppendField(item, 10, 0);
    WCDStackAppendField(item, 11, 0);
    WCDStackAppendField(item, 13, 0);
    return item;
}

static BOOL WCDStackFileLocked(NSString *path) {
    struct stat info;
    return lstat(path.fileSystemRepresentation, &info) == 0 &&
           (info.st_flags & UF_IMMUTABLE) != 0;
}

static void WCDStackSetLocked(NSString *path, BOOL locked) {
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info) != 0) return;
    u_int32_t flags = locked ? (info.st_flags | UF_IMMUTABLE)
                             : (info.st_flags & ~UF_IMMUTABLE);
    if (flags != info.st_flags) chflags(path.fileSystemRepresentation, flags);
}

static void WCDPatchStackingInDirectory(NSString *dir) {
    NSString *key = @"clicfg_msg_media_group_enabled";
    NSString *value = @"2";
    NSString *keyPath = [dir stringByAppendingPathComponent:@"exptappkey.cache"];
    NSString *itemPath = [dir stringByAppendingPathComponent:@"exptappitem.cache"];
    NSData *keyData = [NSData dataWithContentsOfFile:keyPath];
    NSData *itemData = [NSData dataWithContentsOfFile:itemPath];
    if (!keyData || !itemData) return;

    NSMutableArray<NSData *> *ks = [NSMutableArray array];
    NSMutableArray<NSData *> *kvs = [NSMutableArray array];
    NSMutableArray<NSData *> *iks = [NSMutableArray array];
    NSMutableArray<NSData *> *ivs = [NSMutableArray array];
    BOOL keyHeader = NO, itemHeader = NO;
    if (!WCDStackParseContainer(keyData, ks, kvs, &keyHeader) ||
        !WCDStackParseContainer(itemData, iks, ivs, &itemHeader)) {
        WCDLogImageRequest([NSString stringWithFormat:@"STACK skip parse %@",
            dir.stringByDeletingLastPathComponent.lastPathComponent]);
        return;
    }

    NSData *keyBytes = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSInteger keyIdx = -1;
    for (NSUInteger i = 0; i < ks.count; i++) {
        if ([ks[i] isEqualToData:keyBytes]) { keyIdx = (NSInteger)i; break; }
    }

    if (keyIdx >= 0) {
        NSData *eidBytes = kvs[(NSUInteger)keyIdx];
        NSInteger itemIdx = -1;
        for (NSUInteger i = 0; i < iks.count; i++) {
            if ([iks[i] isEqualToData:eidBytes]) { itemIdx = (NSInteger)i; break; }
        }
        if (itemIdx >= 0) {
            NSString *current = WCDStackItemArgs(ivs[(NSUInteger)itemIdx])[key];
            if ([current isEqualToString:value]) {
                // fix67: lock the cache so WeChat's server sync cannot
                // write its experiment table back over the key (WCLab
                // locks after writing by default for the same reason).
                WCDStackSetLocked(keyPath, YES);
                WCDStackSetLocked(itemPath, YES);
                WCDLogImageRequest(@"STACK ok already 2 locked");
                return;
            }
            NSData *patched = WCDStackPatchItem(ivs[(NSUInteger)itemIdx], key, value, YES);
            if (!patched) {
                WCDLogImageRequest(@"STACK skip patch");
                return;
            }
            ivs[(NSUInteger)itemIdx] = patched;
        } else {
            NSString *eid = [[NSString alloc] initWithData:eidBytes encoding:NSUTF8StringEncoding];
            uint32_t eidNum = eid.length ? (uint32_t)strtoul(eid.UTF8String, NULL, 10) : 0;
            if (eidNum == 0) {
                eidNum = 0x7F000001u;
                eid = [NSString stringWithFormat:@"%u", eidNum];
                kvs[(NSUInteger)keyIdx] = [eid dataUsingEncoding:NSUTF8StringEncoding];
            }
            [iks addObject:[eid dataUsingEncoding:NSUTF8StringEncoding]];
            [ivs addObject:WCDStackSyntheticItem(eidNum, key, value)];
        }
    } else {
        // New key: hang it on a live donor item WeChat already accepts,
        // so an unknown synthetic exptId cannot be filtered out.
        BOOL reused = NO;
        uint64_t now = (uint64_t)[NSDate date].timeIntervalSince1970;
        for (NSUInteger i = 0; i < ivs.count && !reused; i++) {
            uint32_t donorId = 0;
            uint64_t donorEnd = 0;
            if (!WCDStackItemInfo(ivs[i], &donorId, &donorEnd) || donorId == 0) continue;
            if (donorEnd != 0 && donorEnd < now) continue;
            NSData *patched = WCDStackPatchItem(ivs[i], key, value, NO);
            if (!patched) continue;
            ivs[i] = patched;
            [ks addObject:keyBytes];
            [kvs addObject:iks[i]];
            reused = YES;
        }
        if (!reused) {
            uint32_t synthetic = 0x7F000001u;
            BOOL taken = YES;
            while (taken) {
                taken = NO;
                NSString *candidate = [NSString stringWithFormat:@"%u", synthetic];
                for (NSData *existing in iks) {
                    NSString *eid = [[NSString alloc] initWithData:existing encoding:NSUTF8StringEncoding];
                    if ([eid isEqualToString:candidate]) { taken = YES; synthetic++; break; }
                }
            }
            NSString *eid = [NSString stringWithFormat:@"%u", synthetic];
            [ks addObject:keyBytes];
            [kvs addObject:[eid dataUsingEncoding:NSUTF8StringEncoding]];
            [iks addObject:[eid dataUsingEncoding:NSUTF8StringEncoding]];
            [ivs addObject:WCDStackSyntheticItem(synthetic, key, value)];
        }
    }

    NSData *newKeyData = WCDStackEncodeContainer(ks, kvs, keyHeader);
    NSData *newItemData = WCDStackEncodeContainer(iks, ivs, itemHeader);

    // One-time backup of the untouched originals.
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *backupDir = [[NSHomeDirectory() stringByAppendingPathComponent:@"Documents/WCDuoStyleExptBackup"]
        stringByAppendingPathComponent:dir.stringByDeletingLastPathComponent.lastPathComponent];
    if (![fm fileExistsAtPath:[backupDir stringByAppendingPathComponent:@"exptappkey.cache"]]) {
        [fm createDirectoryAtPath:backupDir withIntermediateDirectories:YES attributes:nil error:nil];
        [keyData writeToFile:[backupDir stringByAppendingPathComponent:@"exptappkey.cache"] atomically:YES];
        [itemData writeToFile:[backupDir stringByAppendingPathComponent:@"exptappitem.cache"] atomically:YES];
    }

    BOOL keyLocked = WCDStackFileLocked(keyPath);
    BOOL itemLocked = WCDStackFileLocked(itemPath);
    if (keyLocked) WCDStackSetLocked(keyPath, NO);
    if (itemLocked) WCDStackSetLocked(itemPath, NO);

    BOOL ok = [newItemData writeToFile:itemPath options:NSDataWritingAtomic error:nil] &&
              [[NSData dataWithContentsOfFile:itemPath] isEqualToData:newItemData];
    if (ok) {
        ok = [newKeyData writeToFile:keyPath options:NSDataWritingAtomic error:nil] &&
             [[NSData dataWithContentsOfFile:keyPath] isEqualToData:newKeyData];
    }
    if (!ok) {
        [itemData writeToFile:itemPath options:NSDataWritingAtomic error:nil];
        [keyData writeToFile:keyPath options:NSDataWritingAtomic error:nil];
    }
    if (ok) {
        WCDStackSetLocked(keyPath, YES);
        WCDStackSetLocked(itemPath, YES);
    } else {
        if (keyLocked) WCDStackSetLocked(keyPath, YES);
        if (itemLocked) WCDStackSetLocked(itemPath, YES);
    }
    WCDLogImageRequest([NSString stringWithFormat:@"STACK %@ %@",
        ok ? @"patched" : @"FAILED rolled back",
        dir.stringByDeletingLastPathComponent.lastPathComponent]);
}


// fix70: WCRefine's 强开图片合并发送 works in-process, not via the
// experiment cache: WeChat reads clicfg keys through getExpt:withDef:
// family getters. Cache value 2 opened the picker option but sends
// still split, so override the getter itself for this one key.
// The owning class name is unknown, so discover classes responding
// to these selectors at runtime and hook them, logging what matched.
static void WCDEnsureMediaGroupStacking(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *home = NSHomeDirectory();
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    for (NSString *base in @[@"Library/WechatPrivate", @"Library/Caches"]) {
        NSString *basePath = [home stringByAppendingPathComponent:base];
        NSString *direct = [basePath stringByAppendingPathComponent:@"mmexpt"];
        if ([fm fileExistsAtPath:[direct stringByAppendingPathComponent:@"exptappkey.cache"]]) {
            [dirs addObject:direct];
        }
        for (NSString *child in [fm contentsOfDirectoryAtPath:basePath error:nil]) {
            NSString *candidate = [[basePath stringByAppendingPathComponent:child]
                stringByAppendingPathComponent:@"mmexpt"];
            if ([fm fileExistsAtPath:[candidate stringByAppendingPathComponent:@"exptappkey.cache"]] &&
                [fm fileExistsAtPath:[candidate stringByAppendingPathComponent:@"exptappitem.cache"]]) {
                [dirs addObject:candidate];
            }
        }
    }
    if (dirs.count == 0) {
        WCDLogImageRequest(@"STACK no mmexpt directory found");
        return;
    }
    for (NSString *dir in dirs) WCDPatchStackingInDirectory(dir);
}

static void WCDInstallAllHooks(void) {
    unsigned visualCount = WCDInstallVisualSwitchHooks();
    unsigned softEdgeCount = WCDInstallSoftEdgeHooks();
    unsigned glassCount = WCDInstallLowIOSGlassHooks();
    unsigned layoutCount = WCDInstallLayoutHooks();
    unsigned bubbleCount = WCDInstallBubbleHooks();
    unsigned menuCount = WCDInstallMenuGlassHooks();
    if (visualCount || softEdgeCount || glassCount || layoutCount || bubbleCount || menuCount) {
        NSLog(@"[WCDuoStyle] installed hooks: visual=%u softEdge=%u lowIOSGlass=%u layout=%u menu=%u",
              visualCount, softEdgeCount, glassCount, layoutCount, menuCount);
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                WCDCleanExistingViews(window);
                WCDInvalidateLayout(window.rootViewController);
            }
        }
    }
}

__attribute__((constructor)) static void WCDStart(void) {
    if (strcmp(getprogname(), "WeChat")) return;
    @autoreleasepool {
        WCDEnsureMediaGroupStacking();
        WCDInstallVisualSwitchHooks();
        WCDInstallSoftEdgeHooks();
        WCDInstallLowIOSGlassHooks();
        WCDInstallLayoutHooks();
        WCDInstallBubbleHooks();
        WCDInstallMenuGlassHooks();

        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        for (NSNotificationName name in @[UIApplicationDidFinishLaunchingNotification,
                                          UIApplicationDidBecomeActiveNotification]) {
            [center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                            usingBlock:^(__unused NSNotification *notification) { WCDInstallAllHooks(); }];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (UIApplication.sharedApplication.applicationState != UIApplicationStateInactive) {
                WCDInstallAllHooks();
            }
        });
    }
}

