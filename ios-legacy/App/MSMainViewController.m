#import "MSMainViewController.h"
#import "MSPlayerEngine.h"
#import "MSPlaybackLogic.h"
#import "MSSettings.h"
#import "MSModels.h"
#import "MSUtilities.h"
#import "MSLyrics.h"
#import "MSPluginManager.h"
#import "MSFloatingBall.h"
#import "MSLyricMakerViewController.h"
#import "MSUI.h"
#import "MSTagReader.h"
#import "MSArchive.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

enum {
    kPagePlaylist = 0,
    kPageLyrics = 1,
    kPageLibrary = 2,
    kPageSearch = 3,
    kPageUpload = 4,
    kPagePlugins = 5,
    kPageSettings = 6
};

/// 圆形封面视图（展开播放面板用）。
@interface MSArtworkView : UIView
@property (nonatomic, strong) UIImage *image;
@end
@implementation MSArtworkView
- (void)setImage:(UIImage *)image {
    if (_image == image) return;
    _image = image;
    [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGRect r = CGRectInset(self.bounds, 1, 1);
    UIBezierPath *clip = [UIBezierPath bezierPathWithOvalInRect:r];
    CGContextSaveGState(ctx);
    [clip addClip];
    if (_image) {
        CGFloat scale = MAX(r.size.width / _image.size.width, r.size.height / _image.size.height);
        CGFloat dw = _image.size.width * scale, dh = _image.size.height * scale;
        [_image drawInRect:CGRectMake(r.origin.x + (r.size.width - dw) / 2.0,
                                      r.origin.y + (r.size.height - dh) / 2.0, dw, dh)];
    } else {
        [[UIColor colorWithWhite:0.91 alpha:1] setFill];
        CGContextFillEllipseInRect(ctx, r);
        NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:r.size.width * 0.4],
                                NSForegroundColorAttributeName: [UIColor colorWithWhite:0.67 alpha:1]};
        NSString *note = @"♪";
        CGSize ns = [note sizeWithAttributes:attrs];
        [note drawAtPoint:CGPointMake(r.origin.x + (r.size.width - ns.width) / 2.0,
                                      r.origin.y + (r.size.height - ns.height) / 2.0) withAttributes:attrs];
    }
    CGContextRestoreGState(ctx);
}
@end

/// 通用多行文本输入弹窗（用于上传歌词）。
@interface MSTextInputViewController : UIViewController
@property (nonatomic, copy) NSString *initialText;
@property (nonatomic, copy) void (^onSubmit)(NSString *text);
+ (void)presentFrom:(UIViewController *)host title:(NSString *)title initialText:(NSString *)text
             onSubmit:(void (^)(NSString *text))onSubmit;
@end
@implementation MSTextInputViewController {
    UITextView *_textView;
}
+ (void)presentFrom:(UIViewController *)host title:(NSString *)title initialText:(NSString *)text
             onSubmit:(void (^)(NSString *))onSubmit {
    MSTextInputViewController *vc = [[MSTextInputViewController alloc] initWithNibName:nil bundle:nil];
    vc.title = title;
    vc.initialText = text ?: @"";
    vc.onSubmit = onSubmit;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    [host presentViewController:nav animated:YES completion:nil];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    if ([self respondsToSelector:@selector(edgesForExtendedLayout)]) self.edgesForExtendedLayout = UIRectEdgeNone;
    self.view.backgroundColor = [UIColor whiteColor];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                                           target:self action:@selector(onCancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"上传" style:UIBarButtonItemStyleDone
                                                                              target:self action:@selector(onSubmitTap)];
    _textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    _textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _textView.font = [UIFont systemFontOfSize:14];
    _textView.text = _initialText;
    [self.view addSubview:_textView];
}
- (void)onCancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)onSubmitTap {
    NSString *t = _textView.text ?: @"";
    void (^h)(NSString *) = self.onSubmit;
    [self dismissViewControllerAnimated:YES completion:^{ if (h) h(t); }];
}
@end

@interface MSMainViewController () <UITableViewDataSource, UITableViewDelegate, MSPlayerEngineListener, UIDocumentPickerDelegate, UITextFieldDelegate> {
    BOOL _seeking;
    BOOL _pendingUpload;
    BOOL _importingFolder;
    NSInteger _highlightLyricRow;
    NSInteger _currentPage;
}
@property (nonatomic, strong) MSPlayerEngine *player;
@property (nonatomic, strong) MSSettings *settings;
@property (nonatomic, strong) MSPluginManager *plugins;

@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) MSArtworkView *cover;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *artistLabel;
@property (nonatomic, strong) UILabel *lyricLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UILabel *durationLabel;
@property (nonatomic, strong) UISlider *progressSlider;
@property (nonatomic, strong) UIButton *prevBtn;
@property (nonatomic, strong) UIButton *playBtn;
@property (nonatomic, strong) UIButton *nextBtn;
@property (nonatomic, strong) UIButton *floatBtn;
@property (nonatomic, strong) UIButton *modeBtn;
@property (nonatomic, strong) UIButton *sortBtn;

@property (nonatomic, strong) UIScrollView *tabScroll;
@property (nonatomic, strong) NSMutableArray *tabButtons;
@property (nonatomic, strong) NSArray *tabTitles;
@property (nonatomic, strong) UIView *pagesContainer;
@property (nonatomic, strong) NSMutableArray *pages;

@property (nonatomic, strong) UIView *playlistPage;
@property (nonatomic, strong) UITableView *playlistTable;
@property (nonatomic, strong) UIButton *addMusicBtn;
@property (nonatomic, strong) UIButton *scanMusicBtn;
@property (nonatomic, strong) UIButton *importFolderBtn;
@property (nonatomic, strong) UIButton *clearListBtn;
@property (nonatomic, strong) UILabel *importStatusLabel;

@property (nonatomic, strong) UIView *lyricsPage;
@property (nonatomic, strong) UITableView *lyricsTable;
@property (nonatomic, strong) UIButton *makerBtn;
@property (nonatomic, strong) UIButton *versionsBtn;
@property (nonatomic, strong) UIButton *uploadLyricBtn;
@property (nonatomic, strong) UILabel *lyricsSourceLabel;

@property (nonatomic, strong) UIView *libraryPage;
@property (nonatomic, strong) UITableView *libraryTable;
@property (nonatomic, strong) UIButton *libraryRefreshBtn;
@property (nonatomic, strong) UILabel *libraryStatusLabel;
@property (nonatomic, strong) NSArray *libraryTracks;

@property (nonatomic, strong) UIView *searchPage;
@property (nonatomic, strong) UITableView *searchTable;
@property (nonatomic, strong) UITextField *searchField;
@property (nonatomic, strong) UIButton *searchBtn;
@property (nonatomic, strong) UILabel *searchStatusLabel;
@property (nonatomic, strong) NSArray *searchResults;

@property (nonatomic, strong) UIView *uploadPage;
@property (nonatomic, strong) UIButton *uploadPickBtn;
@property (nonatomic, strong) UILabel *uploadStatusLabel;

@property (nonatomic, strong) UIView *pluginsPage;
@property (nonatomic, strong) UIButton *pluginRefreshBtn;
@property (nonatomic, strong) UIButton *pluginLoadBtn;
@property (nonatomic, strong) UIButton *pluginUnloadBtn;
@property (nonatomic, strong) UITextView *pluginInfoView;
@property (nonatomic, strong) UIScrollView *pluginButtonScroll;

@property (nonatomic, strong) UIScrollView *settingsScroll;
@property (nonatomic, strong) UITextField *serverField;
@property (nonatomic, strong) UITextField *userField;
@property (nonatomic, strong) UITextField *passField;
@property (nonatomic, strong) UILabel *loginStatusLabel;
@property (nonatomic, strong) UISlider *volumeSlider;
@property (nonatomic, strong) UISwitch *snapSwitch;
@end

@implementation MSMainViewController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        self.player = [MSPlayerEngine shared];
        self.settings = [MSSettings shared];
        self.plugins = [MSPluginManager shared];
        self.libraryTracks = @[];
        self.searchResults = @[];
        self.tabTitles = @[@"播放列表", @"歌词", @"曲库", @"搜索", @"上传", @"插件", @"设置"];
        self.tabButtons = [NSMutableArray array];
        self.pages = [NSMutableArray array];
        _currentPage = kPagePlaylist;
        _highlightLyricRow = -2;
    }
    return self;
}

- (void)dealloc {
    [self.player removeListener:self];
}

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor darkGrayColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:12];
    b.layer.borderColor = [UIColor colorWithWhite:0.80 alpha:1].CGColor;
    b.layer.borderWidth = 1;
    b.layer.cornerRadius = 6;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UILabel *)labelWithText:(NSString *)text size:(CGFloat)size color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = [UIFont systemFontOfSize:size];
    l.textColor = color;
    l.backgroundColor = [UIColor clearColor];
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    return l;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor whiteColor];
    [self buildPlayerPanel];
    [self buildTabs];
    self.pagesContainer = [[UIView alloc] init];
    [self.view addSubview:_pagesContainer];
    [self buildPages];
    [self.player addListener:self];
    self.plugins.onPluginsChanged = ^{
        [self updatePluginsUI];
    };
    [self.player loadPlaylistFromDisk];
    [self scanMusicDir];
    [self refreshAllUI];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutInterface];
}

- (CGFloat)topInset {
    CGRect sb = [UIApplication sharedApplication].statusBarFrame;
    CGFloat h = (sb.size.height > 0 && sb.size.height < 60) ? sb.size.height : 20.0;
    if (h < 20) h = 20;
    return h;
}

// ---------------------------------------------------------------- player panel

- (void)buildPlayerPanel {
    self.panel = [[UIView alloc] init];
    _panel.backgroundColor = [UIColor colorWithWhite:0.98 alpha:1];
    _panel.layer.borderColor = [UIColor colorWithWhite:0.88 alpha:1].CGColor;
    _panel.layer.borderWidth = 1;
    [self.view addSubview:_panel];

    self.cover = [[MSArtworkView alloc] init];
    self.cover.backgroundColor = [UIColor clearColor];
    [_panel addSubview:_cover];

    self.titleLabel = [self labelWithText:@"未在播放" size:15 color:[UIColor colorWithWhite:0.13 alpha:1]];
    self.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    self.artistLabel = [self labelWithText:@"" size:11 color:[UIColor colorWithWhite:0.47 alpha:1]];
    self.lyricLabel = [self labelWithText:@"" size:12 color:[UIColor colorWithRed:0.23 green:0.43 blue:0.65 alpha:1]];
    self.statusLabel = [self labelWithText:@"MAKASOUNDER · 系统解码器 · WTFPL v2" size:10 color:[UIColor grayColor]];
    [_panel addSubview:_titleLabel];
    [_panel addSubview:_artistLabel];
    [_panel addSubview:_lyricLabel];
    [_panel addSubview:_statusLabel];

    self.progressSlider = [[UISlider alloc] init];
    _progressSlider.minimumValue = 0;
    _progressSlider.maximumValue = 1;
    _progressSlider.continuous = YES;
    [_progressSlider addTarget:self action:@selector(onSliderDown) forControlEvents:UIControlEventTouchDown];
    [_progressSlider addTarget:self action:@selector(onSliderChanged) forControlEvents:UIControlEventValueChanged];
    [_progressSlider addTarget:self action:@selector(onSliderUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [_panel addSubview:_progressSlider];

    self.timeLabel = [self labelWithText:@"00:00" size:10 color:[UIColor grayColor]];
    self.durationLabel = [self labelWithText:@"00:00" size:10 color:[UIColor grayColor]];
    _durationLabel.textAlignment = NSTextAlignmentRight;
    [_panel addSubview:_timeLabel];
    [_panel addSubview:_durationLabel];

    self.prevBtn = [self buttonWithTitle:@"⏮" action:@selector(onPrev)];
    self.playBtn = [self buttonWithTitle:@"▶" action:@selector(onPlayPause)];
    self.nextBtn = [self buttonWithTitle:@"⏭" action:@selector(onNext)];
    self.floatBtn = [self buttonWithTitle:@"悬浮球" action:@selector(onFloatToggle)];
    self.modeBtn = [self buttonWithTitle:@"顺序" action:@selector(onModeCycle)];
    self.sortBtn = [self buttonWithTitle:@"自定义" action:@selector(onSortCycle)];
    for (UIButton *b in @[_prevBtn, _playBtn, _nextBtn, _floatBtn, _modeBtn, _sortBtn]) {
        b.titleLabel.font = [UIFont systemFontOfSize:11];
        [_panel addSubview:b];
    }
}

- (void)layoutPlayerPanelWithWidth:(CGFloat)w top:(CGFloat)top {
    CGFloat ph = 172;
    _panel.frame = CGRectMake(0, top, w, ph);
    _cover.frame = CGRectMake(8, 8, 56, 56);
    CGFloat tx = 72, tw = w - tx - 8;
    _titleLabel.frame = CGRectMake(tx, 8, tw, 20);
    _artistLabel.frame = CGRectMake(tx, 28, tw, 15);
    _lyricLabel.frame = CGRectMake(tx, 44, tw, 17);
    _statusLabel.frame = CGRectMake(10, 67, w - 20, 14);
    _progressSlider.frame = CGRectMake(10, 83, w - 20, 20);
    _timeLabel.frame = CGRectMake(10, 103, 46, 13);
    _durationLabel.frame = CGRectMake(w - 56, 103, 46, 13);
    CGFloat gap = 4, bw = (w - 20 - gap * 5) / 6.0;
    CGFloat y = 120, bh = 32;
    _prevBtn.frame = CGRectMake(10, y, bw, bh);
    _playBtn.frame = CGRectMake(10 + (bw + gap), y, bw, bh);
    _nextBtn.frame = CGRectMake(10 + (bw + gap) * 2, y, bw, bh);
    _floatBtn.frame = CGRectMake(10 + (bw + gap) * 3, y, bw, bh);
    _modeBtn.frame = CGRectMake(10 + (bw + gap) * 4, y, bw, bh);
    _sortBtn.frame = CGRectMake(10 + (bw + gap) * 5, y, bw, bh);
}

- (void)buildTabs {
    self.tabScroll = [[UIScrollView alloc] init];
    _tabScroll.showsHorizontalScrollIndicator = NO;
    _tabScroll.backgroundColor = [UIColor colorWithWhite:0.94 alpha:1];
    [self.view addSubview:_tabScroll];
    for (NSInteger i = 0; i < (NSInteger)[_tabTitles count]; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        [b setTitle:_tabTitles[(NSUInteger)i] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor darkGrayColor] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor colorWithRed:0.15 green:0.40 blue:0.75 alpha:1] forState:UIControlStateSelected];
        b.titleLabel.font = [UIFont systemFontOfSize:13];
        b.tag = i;
        [b addTarget:self action:@selector(onTab:) forControlEvents:UIControlEventTouchUpInside];
        [_tabScroll addSubview:b];
        [_tabButtons addObject:b];
    }
    [self selectTab:0];
}

- (void)selectTab:(NSInteger)index {
    _currentPage = index;
    for (NSInteger i = 0; i < (NSInteger)[_tabButtons count]; i++) {
        UIButton *b = _tabButtons[(NSUInteger)i];
        b.selected = (i == index);
        b.backgroundColor = (i == index) ? [UIColor whiteColor] : [UIColor clearColor];
    }
}

- (void)onTab:(UIButton *)sender {
    [self switchToPage:sender.tag];
}
- (void)switchToPage:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)[_pages count]) return;
    [self selectTab:index];
    for (UIView *v in _pages) v.hidden = YES;
    ((UIView *)_pages[(NSUInteger)index]).hidden = NO;
    if (index == kPageLyrics) [self reloadLyricsUI];
    if (index == kPageLibrary && [(_libraryTracks ?: @[]) count] == 0) [self reloadLibrary];
    if (index == kPagePlugins) [self updatePluginsUI];
    if (index == kPageSettings) [self refreshSettingsUI];
    // 切页后关闭键盘
    [self.view endEditing:YES];
}

// ---------------------------------------------------------------- pages

- (UITableView *)tableWithTag:(NSInteger)tag rowHeight:(CGFloat)rh {
    UITableView *t = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    t.tag = tag;
    t.dataSource = self;
    t.delegate = self;
    t.rowHeight = rh;
    t.backgroundColor = [UIColor whiteColor];
    return t;
}

- (void)buildPages {
    CGFloat br = 0; // build frames initially, laid out later
    (void)br;

    // 播放列表页
    self.playlistPage = [[UIView alloc] init];
    self.addMusicBtn = [self buttonWithTitle:@"添加音乐" action:@selector(onAddMusic)];
    self.importFolderBtn = [self buttonWithTitle:@"导入文件夹" action:@selector(onImportFolder)];
    self.scanMusicBtn = [self buttonWithTitle:@"扫描目录" action:@selector(onScanMusic)];
    self.clearListBtn = [self buttonWithTitle:@"清空列表" action:@selector(onClearList)];
    [_playlistPage addSubview:_addMusicBtn];
    [_playlistPage addSubview:_importFolderBtn];
    [_playlistPage addSubview:_scanMusicBtn];
    [_playlistPage addSubview:_clearListBtn];
    self.importStatusLabel = [self labelWithText:@"" size:11 color:[UIColor darkGrayColor]];
    [_playlistPage addSubview:_importStatusLabel];
    self.playlistTable = [self tableWithTag:1 rowHeight:54];
    [_playlistPage addSubview:_playlistTable];
    [_pages addObject:_playlistPage];

    // 歌词页
    self.lyricsPage = [[UIView alloc] init];
    self.makerBtn = [self buttonWithTitle:@"歌词制作器" action:@selector(onLyricMaker)];
    self.versionsBtn = [self buttonWithTitle:@"歌词版本" action:@selector(onLyricVersions)];
    self.uploadLyricBtn = [self buttonWithTitle:@"上传歌词" action:@selector(onUploadLyrics)];
    [_lyricsPage addSubview:_makerBtn];
    [_lyricsPage addSubview:_versionsBtn];
    [_lyricsPage addSubview:_uploadLyricBtn];
    self.lyricsSourceLabel = [self labelWithText:@"歌词来源：无" size:11 color:[UIColor grayColor]];
    [_lyricsPage addSubview:_lyricsSourceLabel];
    self.lyricsTable = [self tableWithTag:2 rowHeight:38];
    [_lyricsPage addSubview:_lyricsTable];
    [_pages addObject:_lyricsPage];

    // 曲库页
    self.libraryPage = [[UIView alloc] init];
    self.libraryRefreshBtn = [self buttonWithTitle:@"刷新曲库" action:@selector(onLibraryRefresh)];
    [_libraryPage addSubview:_libraryRefreshBtn];
    self.libraryStatusLabel = [self labelWithText:@"点击刷新获取服务器曲库" size:11 color:[UIColor grayColor]];
    _libraryStatusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_libraryPage addSubview:_libraryStatusLabel];
    self.libraryTable = [self tableWithTag:3 rowHeight:56];
    [_libraryPage addSubview:_libraryTable];
    [_pages addObject:_libraryPage];

    // 搜索页
    self.searchPage = [[UIView alloc] init];
    self.searchField = [[UITextField alloc] init];
    _searchField.borderStyle = UITextBorderStyleRoundedRect;
    _searchField.placeholder = @"歌曲 / 艺术家 / 专辑";
    _searchField.font = [UIFont systemFontOfSize:13];
    _searchField.returnKeyType = UIReturnKeySearch;
    _searchField.delegate = (id)self;
    [_searchPage addSubview:_searchField];
    self.searchBtn = [self buttonWithTitle:@"搜索" action:@selector(onSearch)];
    [_searchPage addSubview:_searchBtn];
    self.searchStatusLabel = [self labelWithText:@"点击结果可流式播放或下载加入列表" size:11 color:[UIColor grayColor]];
    [_searchPage addSubview:_searchStatusLabel];
    self.searchTable = [self tableWithTag:4 rowHeight:54];
    [_searchPage addSubview:_searchTable];
    [_pages addObject:_searchPage];

    // 上传页
    self.uploadPage = [[UIView alloc] init];
    self.uploadPickBtn = [self buttonWithTitle:@"选择音乐文件并上传" action:@selector(onPickUpload)];
    [_uploadPage addSubview:_uploadPickBtn];
    self.uploadStatusLabel = [self labelWithText:@"上传的音乐进入服务器待审核列表；需要先登录。\n\n支持格式：mp3 / flac / m4a / ogg / opus / wav 等" size:12 color:[UIColor darkGrayColor]];
    _uploadStatusLabel.numberOfLines = 0;
    _uploadStatusLabel.lineBreakMode = NSLineBreakByWordWrapping;
    [_uploadPage addSubview:_uploadStatusLabel];
    [_pages addObject:_uploadPage];

    // 插件页
    self.pluginsPage = [[UIView alloc] init];
    self.pluginRefreshBtn = [self buttonWithTitle:@"刷新" action:@selector(onPluginRefresh)];
    self.pluginLoadBtn = [self buttonWithTitle:@"加载插件" action:@selector(onPluginLoad)];
    self.pluginUnloadBtn = [self buttonWithTitle:@"卸载全部" action:@selector(onPluginUnload)];
    [_pluginsPage addSubview:_pluginRefreshBtn];
    [_pluginsPage addSubview:_pluginLoadBtn];
    [_pluginsPage addSubview:_pluginUnloadBtn];
    self.pluginInfoView = [[UITextView alloc] init];
    _pluginInfoView.editable = NO;
    _pluginInfoView.font = [UIFont systemFontOfSize:12];
    _pluginInfoView.textColor = [UIColor darkGrayColor];
    _pluginInfoView.backgroundColor = [UIColor colorWithWhite:0.97 alpha:1];
    [_pluginsPage addSubview:_pluginInfoView];
    self.pluginButtonScroll = [[UIScrollView alloc] init];
    _pluginButtonScroll.showsHorizontalScrollIndicator = NO;
    _pluginButtonScroll.backgroundColor = [UIColor colorWithWhite:0.95 alpha:1];
    [_pluginsPage addSubview:_pluginButtonScroll];
    [_pages addObject:_pluginsPage];

    // 设置页
    [self buildSettingsPage];

    for (UIView *p in _pages) {
        p.hidden = YES;
        [_pagesContainer addSubview:p];
    }
    ((UIView *)_pages[(NSUInteger)kPagePlaylist]).hidden = NO;
}

- (void)buildSettingsPage {
    self.settingsScroll = [[UIScrollView alloc] init];
    _settingsScroll.backgroundColor = [UIColor whiteColor];
    _settingsScroll.alwaysBounceVertical = YES;
    [_pages addObject:_settingsScroll];

    CGFloat y = 12;
    UILabel *serverLbl = [self labelWithText:@"服务器地址（如 http://192.168.1.2:18080）" size:12 color:[UIColor darkGrayColor]];
    serverLbl.frame = CGRectMake(12, y, 296, 18); [_settingsScroll addSubview:serverLbl]; y += 20;
    self.serverField = [[UITextField alloc] initWithFrame:CGRectMake(12, y, 296, 34)];
    _serverField.borderStyle = UITextBorderStyleRoundedRect;
    _serverField.font = [UIFont systemFontOfSize:13];
    _serverField.placeholder = @"http://host:port";
    _serverField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _serverField.autocorrectionType = UITextAutocorrectionTypeNo;
    _serverField.keyboardType = UIKeyboardTypeURL;
    [_settingsScroll addSubview:_serverField]; y += 42;

    UILabel *userLbl = [self labelWithText:@"用户名 / 密码" size:12 color:[UIColor darkGrayColor]];
    userLbl.frame = CGRectMake(12, y, 296, 18); [_settingsScroll addSubview:userLbl]; y += 20;
    self.userField = [[UITextField alloc] initWithFrame:CGRectMake(12, y, 296, 34)];
    _userField.borderStyle = UITextBorderStyleRoundedRect;
    _userField.font = [UIFont systemFontOfSize:13];
    _userField.placeholder = @"用户名";
    _userField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _userField.autocorrectionType = UITextAutocorrectionTypeNo;
    [_settingsScroll addSubview:_userField]; y += 40;
    self.passField = [[UITextField alloc] initWithFrame:CGRectMake(12, y, 296, 34)];
    _passField.borderStyle = UITextBorderStyleRoundedRect;
    _passField.font = [UIFont systemFontOfSize:13];
    _passField.placeholder = @"密码";
    _passField.secureTextEntry = YES;
    [_settingsScroll addSubview:_passField]; y += 42;

    NSArray *titles = @[@"测试连接", @"登录", @"注册", @"退出登录"];
    NSArray *sels = @[@"onTestConn", @"onLogin", @"onRegister", @"onLogout"];
    for (NSInteger i = 0; i < 4; i++) {
        UIButton *b = [self buttonWithTitle:titles[(NSUInteger)i] action:NSSelectorFromString(sels[(NSUInteger)i])];
        b.frame = CGRectMake(12 + i * 75, y, 71, 34);
        [_settingsScroll addSubview:b];
    }
    y += 42;
    self.loginStatusLabel = [self labelWithText:@"未登录" size:12 color:[UIColor grayColor]];
    _loginStatusLabel.frame = CGRectMake(12, y, 296, 20);
    [_settingsScroll addSubview:_loginStatusLabel]; y += 28;

    UILabel *volLbl = [self labelWithText:@"音量" size:12 color:[UIColor darkGrayColor]];
    volLbl.frame = CGRectMake(12, y, 60, 24); [_settingsScroll addSubview:volLbl];
    self.volumeSlider = [[UISlider alloc] initWithFrame:CGRectMake(74, y, 234, 24)];
    _volumeSlider.minimumValue = 0; _volumeSlider.maximumValue = 1;
    [_volumeSlider addTarget:self action:@selector(onVolumeChanged) forControlEvents:UIControlEventValueChanged];
    [_settingsScroll addSubview:_volumeSlider]; y += 36;

    UILabel *snapLbl = [self labelWithText:@"拖动到边缘自动缩略为圆球" size:12 color:[UIColor darkGrayColor]];
    snapLbl.frame = CGRectMake(12, y, 220, 28); [_settingsScroll addSubview:snapLbl];
    self.snapSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(242, y - 2, 60, 32)];
    [_snapSwitch addTarget:self action:@selector(onSnapChanged) forControlEvents:UIControlEventValueChanged];
    [_settingsScroll addSubview:_snapSwitch]; y += 40;

    UIButton *saveBtn = [self buttonWithTitle:@"保存设置" action:@selector(onSaveSettings)];
    saveBtn.frame = CGRectMake(12, y, 296, 36);
    [_settingsScroll addSubview:saveBtn]; y += 46;

    NSString *about = @"MAKASOUNDER 移动版（旧设备 iOS 原生版）\n\n"
        @"• 许可证：WTFPL v2（详见 LICENSE / docs/LICENSING.md）；播放使用系统解码器（AVFoundation），不打包第三方解码库。\n"
        @"• 免责声明：软件不包含任何音乐内容；在线功能仅连接用户自行配置的服务器；自带服务端为不安全 DEMO，仅供测试，请勿暴露公网。\n"
        @"• 插件：Documents/plugins/*.js，由 JavaScriptCore 执行；第三方脚本与主程序同权限，加载前请确认来源可信。\n"
        @"• 导入文件夹：iOS 11+ 可从“文件”App 选择整个文件夹，音频与 .lrc 会复制到 Documents/Music/<文件夹名>/，原文件夹不会删除。\n• 文件共享：也可通过 iTunes / 文件 App 把音乐与 .lrc 放入 Documents/Music。";
    UITextView *aboutView = [[UITextView alloc] initWithFrame:CGRectMake(12, y, 296, 210)];
    aboutView.editable = NO;
    aboutView.font = [UIFont systemFontOfSize:11];
    aboutView.textColor = [UIColor grayColor];
    aboutView.backgroundColor = [UIColor colorWithWhite:0.97 alpha:1];
    aboutView.text = about;
    [_settingsScroll addSubview:aboutView]; y += 220;
    _settingsScroll.contentSize = CGSizeMake(320, y);
}

// Need declared property for settingsScroll? see interface extension.

- (void)layoutInterface {
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    CGFloat top = [self topInset];
    [self layoutPlayerPanelWithWidth:w top:top];
    CGFloat tabY = top + 172;
    _tabScroll.frame = CGRectMake(0, tabY, w, 36);
    CGFloat tw = 76;
    for (NSInteger i = 0; i < (NSInteger)[_tabButtons count]; i++) {
        UIButton *b = _tabButtons[(NSUInteger)i];
        b.frame = CGRectMake(i * tw, 0, tw, 36);
    }
    _tabScroll.contentSize = CGSizeMake(tw * [_tabButtons count], 36);
    CGFloat contentY = tabY + 36;
    CGFloat ch = MAX(0, h - contentY);
    _pagesContainer.frame = CGRectMake(0, contentY, w, ch);
    for (UIView *p in _pages) p.frame = CGRectMake(0, 0, w, ch);
    [self layoutPageWithWidth:w height:ch];
}

- (void)layoutPageWithWidth:(CGFloat)w height:(CGFloat)h {
    // playlist
    CGFloat gap = 5, bw = (w - 20 - gap * 3) / 4.0;
    _addMusicBtn.frame = CGRectMake(10, 6, bw, 32);
    _importFolderBtn.frame = CGRectMake(10 + (bw + gap), 6, bw, 32);
    _scanMusicBtn.frame = CGRectMake(10 + (bw + gap) * 2, 6, bw, 32);
    _clearListBtn.frame = CGRectMake(10 + (bw + gap) * 3, 6, bw, 32);
    _importStatusLabel.frame = CGRectMake(10, 42, w - 20, 18);
    _playlistTable.frame = CGRectMake(0, 62, w, MAX(0, h - 62));
    // lyrics
    _makerBtn.frame = CGRectMake(10, 6, bw, 32);
    _versionsBtn.frame = CGRectMake(10 + (bw + gap), 6, bw, 32);
    _uploadLyricBtn.frame = CGRectMake(10 + (bw + gap) * 2, 6, bw, 32);
    _lyricsSourceLabel.frame = CGRectMake(10, 44, w - 20, 20);
    _lyricsTable.frame = CGRectMake(0, 68, w, MAX(0, h - 68));
    // library
    _libraryRefreshBtn.frame = CGRectMake(10, 6, 96, 32);
    _libraryStatusLabel.frame = CGRectMake(114, 6, w - 124, 32);
    _libraryTable.frame = CGRectMake(0, 44, w, MAX(0, h - 44));
    // search
    _searchField.frame = CGRectMake(10, 6, w - 10 - 10 - 64 - 6, 32);
    _searchBtn.frame = CGRectMake(w - 10 - 64, 6, 64, 32);
    _searchStatusLabel.frame = CGRectMake(10, 44, w - 20, 20);
    _searchTable.frame = CGRectMake(0, 68, w, MAX(0, h - 68));
    // upload
    _uploadPickBtn.frame = CGRectMake(10, 10, 180, 36);
    _uploadStatusLabel.frame = CGRectMake(10, 56, w - 20, MAX(80, h - 66));
    // plugins
    _pluginRefreshBtn.frame = CGRectMake(10, 6, 64, 32);
    _pluginLoadBtn.frame = CGRectMake(80, 6, 86, 32);
    _pluginUnloadBtn.frame = CGRectMake(172, 6, 86, 32);
    _pluginInfoView.frame = CGRectMake(8, 44, w - 16, MAX(60, h - 44 - 54));
    _pluginButtonScroll.frame = CGRectMake(0, h - 50, w, 48);
    // settings (scrolling)
    _settingsScroll.frame = CGRectMake(0, 0, w, h);
    // widen content controls on larger screens lightly
    if (w > 340) {
        CGFloat extra = w - 328;
        _serverField.frame = CGRectMake(12, _serverField.frame.origin.y, 296 + extra, 34);
        _userField.frame = CGRectMake(12, _userField.frame.origin.y, 296 + extra, 34);
        _passField.frame = CGRectMake(12, _passField.frame.origin.y, 296 + extra, 34);
        _volumeSlider.frame = CGRectMake(74, _volumeSlider.frame.origin.y, 234 + extra, 24);
        _snapSwitch.frame = CGRectMake(w - 12 - 52, _snapSwitch.frame.origin.y, 52, 32);
        _settingsScroll.contentSize = CGSizeMake(w, _settingsScroll.contentSize.height);
    }
}

// ---------------------------------------------------------------- refresh / callbacks

- (void)refreshAllUI {
    [self updatePanel];
    [_playlistTable reloadData];
    [self reloadLyricsUI];
    [self refreshSettingsUI];
    [self updatePluginsUI];
}

- (void)updatePanel {
    MSPlayerEngine *p = _player;
    _cover.image = p.artwork;
    _titleLabel.text = ([p currentTitle].length > 0) ? [p currentTitle] : @"未在播放";
    _artistLabel.text = [p currentArtist];
    _lyricLabel.text = [p currentLyricText];
    [_playBtn setTitle:(p.isPlaying ? @"暂停" : @"▶") forState:UIControlStateNormal];
    [_modeBtn setTitle:MSPlayModeName(p.playMode) forState:UIControlStateNormal];
    [_sortBtn setTitle:MSSortModeName(p.sortMode) forState:UIControlStateNormal];
    [_floatBtn setTitle:([[MSFloatingBallController shared] isShown] ? @"隐藏悬浮" : @"悬浮球") forState:UIControlStateNormal];
    NSString *src = p.lyrics.source ?: @"";
    _statusLabel.text = ([p.statusText length] > 0) ? p.statusText :
        (([src length] > 0) ? [@"歌词：" stringByAppendingString:src] : @"MAKASOUNDER · 系统解码器 · WTFPL v2");
    double dur = p.duration;
    _progressSlider.maximumValue = (dur > 0 ? (float)dur : 1.0f);
    if (!_seeking) _progressSlider.value = (float)MIN(MAX(0.0, p.position), dur > 0 ? dur : 1.0);
    _timeLabel.text = MSFormatTime(p.position);
    _durationLabel.text = MSFormatTime(dur);
}

- (void)reloadLyricsUI {
    _highlightLyricRow = -2;
    [_lyricsTable reloadData];
    NSString *src = _player.lyrics.source;
    _lyricsSourceLabel.text = [NSString stringWithFormat:@"歌词来源：%@（共 %lu 行%@）",
                               ([src length] > 0 ? src : @"无"),
                               (unsigned long)[_player.lyrics.lines count],
                               (_player.lyrics.timed ? @"，已打轴" : @"")];
    [self updateLyricHighlight];
}

- (void)updateLyricHighlight {
    NSInteger idx = [_player.lyrics indexAtMs:(NSInteger)(_player.position * 1000.0)];
    if (idx == _highlightLyricRow) return;
    _highlightLyricRow = idx;
    [_lyricsTable reloadData];
    if (idx >= 0 && idx < (NSInteger)[_player.lyrics.lines count] && _currentPage == kPageLyrics) {
        [_lyricsTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:idx inSection:0]
                             atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
    }
}

- (void)refreshSettingsUI {
    _serverField.text = _settings.serverUrl;
    _userField.text = _settings.serverUser;
    _volumeSlider.value = (float)_settings.volumePercent / 100.0f;
    _snapSwitch.on = _settings.snapEnabled;
    if (_player.online.isLoggedIn) {
        _loginStatusLabel.text = [@"已登录：" stringByAppendingString:_player.online.username];
    } else {
        _loginStatusLabel.text = @"未登录";
    }
}

- (void)updatePluginsUI {
    [_plugins refreshFiles];
    _pluginInfoView.text = [_plugins statusDescription];
    for (UIView *v in [_pluginButtonScroll.subviews copy]) [v removeFromSuperview];
    CGFloat x = 8;
    NSArray *buttons = _plugins.buttons;
    for (NSInteger i = 0; i < (NSInteger)[buttons count]; i++) {
        NSDictionary *d = buttons[(NSUInteger)i];
        UIButton *b = [self buttonWithTitle:d[@"title"] ?: @"插件" action:@selector(onPluginButton:)];
        b.tag = i;
        CGFloat bw = MAX(72, 14.0 * (CGFloat)[(NSString *)d[@"title"] length] + 20);
        b.frame = CGRectMake(x, 7, bw, 34);
        [_pluginButtonScroll addSubview:b];
        x += bw + 6;
    }
    _pluginButtonScroll.contentSize = CGSizeMake(x + 8, 48);
}

// ---------------------------------------------------------------- player listener

- (void)playerStateChanged {
    [self updatePanel];
    if (_currentPage == kPageSettings) {
        // 保留正在编辑的字段，只更新登录状态文字
    }
}
- (void)playerTrackChanged {
    [self updatePanel];
    [_playlistTable reloadData];
    [self reloadLyricsUI];
    [_libraryTable reloadData];
    if (_currentPage == kPagePlaylist) [_playlistTable reloadData];
}
- (void)playerLyricsChanged {
    [self updatePanel];
    [self reloadLyricsUI];
}
- (void)playerProgressChangedPosition:(double)position duration:(double)duration {
    MSPlayerEngine *p = _player;
    if (!_seeking) {
        _progressSlider.maximumValue = (float)(duration > 0 ? duration : 1.0);
        _progressSlider.value = (float)MIN(MAX(0.0, position), duration > 0 ? duration : 1.0);
        _timeLabel.text = MSFormatTime(position);
        _durationLabel.text = MSFormatTime(duration);
    }
    _lyricLabel.text = [p currentLyricText];
    if (_currentPage == kPageLyrics) [self updateLyricHighlight];
}
- (void)playerError:(NSString *)message {
    _statusLabel.text = message;
    MSShowAlert(@"播放错误", message);
}

// ---------------------------------------------------------------- panel actions

- (void)onPrev { [_player playPrev]; }
- (void)onPlayPause { [_player togglePlayPause]; }
- (void)onNext { [_player playNextManual]; }
- (void)onModeCycle {
    [_player cyclePlayMode];
    [self updatePanel];
}
- (void)onSortCycle {
    [_player cycleSortMode];
    [self updatePanel];
    [_playlistTable reloadData];
}
- (void)onFloatToggle {
    MSFloatingBallController *fb = [MSFloatingBallController shared];
    if (fb.isShown) [fb hide]; else [fb show];
    [self updatePanel];
}
- (void)onSliderDown {
    _seeking = YES;
}
- (void)onSliderChanged {
    _timeLabel.text = MSFormatTime(_progressSlider.value);
}
- (void)onSliderUp {
    if (_seeking) {
        _seeking = NO;
        [_player seekTo:(double)_progressSlider.value];
    }
}

// ---------------------------------------------------------------- playlist

- (void)collectAudioInDirectory:(NSString *)dir recursive:(BOOL)recursive into:(NSMutableArray *)found {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (!recursive) {
        for (NSString *relative in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
            if (!MSIsSupportedAudioName(relative)) continue;
            NSString *path = [dir stringByAppendingPathComponent:relative];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:path isDirectory:&isDir] || isDir) continue;
            [found addObject:[MSTrack fromLocalFile:path]];
        }
        return;
    }
    for (NSString *relative in [fm enumeratorAtPath:dir]) {
        if (!MSIsSupportedAudioName(relative)) continue;
        NSString *path = [dir stringByAppendingPathComponent:relative];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:path isDirectory:&isDir] || isDir) continue;
        [found addObject:[MSTrack fromLocalFile:path]];
    }
}

- (void)scanMusicDir {
    NSMutableArray *found = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    [self collectAudioInDirectory:MSMusicDir() recursive:YES into:found];
    // Documents 顶层也兼容旧版直接放入的音乐，避免再次递归 Music 产生重复。
    for (NSString *name in [fm contentsOfDirectoryAtPath:MSDocumentsDir() error:NULL]) {
        if (!MSIsSupportedAudioName(name)) continue;
        NSString *path = [MSDocumentsDir() stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:path isDirectory:&isDir] || isDir) continue;
        [found addObject:[MSTrack fromLocalFile:path]];
    }
    if ([found count] > 0) [_player addTracks:found autoplayIfEmpty:NO];
    [_playlistTable reloadData];
    [self updatePanel];
}

- (void)onScanMusic {
    [self scanMusicDir];
    [_playlistTable reloadData];
    MSShowAlert(@"扫描完成", [NSString stringWithFormat:@"已扫描 Music 目录，当前播放列表 %lu 首。", (unsigned long)[_player.playlist count]]);
}

- (void)onClearList {
    __weak MSMainViewController *weakSelf = self;
    MSShowChoice(@"清空播放列表？", @[@"清空", @"取消"], ^(NSInteger idx) {
        if (idx == 0) {
            [weakSelf.player removeAllTracks];
            [weakSelf refreshAllUI];
        }
    });
}

- (void)onAddMusic {
    _pendingUpload = NO;
    if (NSClassFromString(@"UIDocumentPickerViewController")) {
        UIDocumentPickerViewController *dp = [[UIDocumentPickerViewController alloc]
            initWithDocumentTypes:@[@"public.audio"] inMode:UIDocumentPickerModeImport];
        dp.delegate = self;
        [self presentViewController:dp animated:YES completion:nil];
    } else {
        MSShowAlert(@"iOS 7 文件导入", @"请通过 iTunes 文件共享或第三方工具把音乐放入“MAKASOUNDER”的 Documents/Music 目录，然后点击“扫描目录”。");
    }
}

- (void)onImportFolder {
    if (_importingFolder) return;
    MSShowAlert(@"从“文件”App 导入文件夹",
        @"1. 在“文件”App 长按音乐文件夹，选择“压缩”。\n"
        "2. 长按生成的 ZIP 文件，点“共享”，选择“MAKASOUNDER”。\n"
        "3. 软件会解压音频与歌词到 Documents/Music，并加入播放列表。\n\n"
        "原 ZIP 和原文件夹都不会被删除，确认播放正常后可自行清理。\n"
        "若系统允许直接共享文件夹，也可直接选择 MAKASOUNDER。");
}

- (void)importArchiveAtURL:(NSURL *)url {
    if (!url || _importingFolder) return;
    BOOL accessed = NO;
    if ([url respondsToSelector:@selector(startAccessingSecurityScopedResource)]) {
        accessed = [url startAccessingSecurityScopedResource];
    }
    NSString *source = [url path];
    if (!source || !MSFileExists(source)) {
        if (accessed) [url stopAccessingSecurityScopedResource];
        MSShowAlert(@"导入失败", @"无法读取压缩包。");
        return;
    }
    _importingFolder = YES;
    _importFolderBtn.enabled = NO;
    _importStatusLabel.text = @"正在解压 ZIP…";
    __weak MSMainViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *temp = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"mks-import-%@", [[NSUUID UUID] UUIDString]]];
        NSError *error = nil;
        BOOL ok = MSOpenAudioArchive(source, temp, &error);
        if (accessed) [url stopAccessingSecurityScopedResource];
        dispatch_async(dispatch_get_main_queue(), ^{
            MSMainViewController *self = weakSelf;
            if (!self) {
                [[NSFileManager defaultManager] removeItemAtPath:temp error:NULL];
                return;
            }
            if (!ok) {
                self->_importingFolder = NO;
                self->_importFolderBtn.enabled = YES;
                self->_importStatusLabel.text = @"解压失败";
                MSShowAlert(@"导入失败", error.localizedDescription ?: @"ZIP 解压失败。");
                [[NSFileManager defaultManager] removeItemAtPath:temp error:NULL];
                return;
            }
            [self importPreparedDirectory:temp folderName:[[source lastPathComponent] stringByDeletingPathExtension]];
        });
    });
}

- (void)importPreparedDirectory:(NSString *)source folderName:(NSString *)folderName {
    if (!source || _importingFolder) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    _importingFolder = YES;
    _importFolderBtn.enabled = NO;
    _importStatusLabel.text = @"正在准备导入…";
    __weak MSMainViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *resolvedFolderName = folderName;
        if (!resolvedFolderName || [resolvedFolderName length] == 0) resolvedFolderName = [source lastPathComponent];
        if (!resolvedFolderName || [resolvedFolderName length] == 0) resolvedFolderName = @"导入的音乐";
        NSString *musicRoot = MSMusicDir();
        NSString *dest = [musicRoot stringByAppendingPathComponent:resolvedFolderName];
        NSString *staging = [musicRoot stringByAppendingPathComponent:
            [NSString stringWithFormat:@".import-%@", [[NSUUID UUID] UUIDString]]];
        NSError *error = nil;
        NSMutableArray *copied = [NSMutableArray array];
        NSUInteger audioCount = 0, lrcCount = 0;
        BOOL ok = [fm createDirectoryAtPath:staging withIntermediateDirectories:YES attributes:nil error:&error];
        if (ok) {
            NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:source];
            for (NSString *relative in enumerator) {
                if ([relative hasPrefix:@"."] || [relative rangeOfString:@"/."].location != NSNotFound) continue;
                NSString *src = [source stringByAppendingPathComponent:relative];
                NSDictionary *attrs = [fm attributesOfItemAtPath:src error:NULL];
                if ([[attrs fileType] isEqualToString:NSFileTypeSymbolicLink]) continue;
                BOOL childDir = NO;
                if (![fm fileExistsAtPath:src isDirectory:&childDir]) continue;
                if (childDir) continue;
                BOOL audio = MSIsSupportedAudioName(relative);
                BOOL lyrics = [[MSExtOf(relative) lowercaseString] isEqualToString:@"lrc"];
                if (!audio && !lyrics) continue;
                NSString *target = [staging stringByAppendingPathComponent:relative];
                NSString *parent = [target stringByDeletingLastPathComponent];
                if (![fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:&error]) {
                    ok = NO;
                    break;
                }
                if (![fm copyItemAtPath:src toPath:target error:&error]) {
                    ok = NO;
                    break;
                }
                if (audio) audioCount++; else lrcCount++;
                [copied addObject:target];
                dispatch_async(dispatch_get_main_queue(), ^{
                    weakSelf.importStatusLabel.text = [NSString stringWithFormat:@"正在导入… 音频 %lu 首，歌词 %lu 个",
                        (unsigned long)audioCount, (unsigned long)lrcCount];
                });
            }
        }
        if (ok && audioCount == 0) {
            error = [NSError errorWithDomain:@"MAKASOUNDER" code:1 userInfo:@{
                NSLocalizedDescriptionKey: @"这个文件夹里没有可识别的音频文件。"}];
            ok = NO;
        }
        if (ok) {
            NSUInteger suffix = 2;
            while ([fm fileExistsAtPath:dest]) {
                dest = [musicRoot stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"%@-%lu", resolvedFolderName, (unsigned long)suffix++]];
            }
            ok = [fm moveItemAtPath:staging toPath:dest error:&error];
        }
        if (!ok) [fm removeItemAtPath:staging error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            MSMainViewController *self = weakSelf;
            if (!self) return;
            self->_importingFolder = NO;
            self->_importFolderBtn.enabled = YES;
            if (!ok) {
                self->_importStatusLabel.text = @"导入失败，未加入播放列表";
                MSShowAlert(@"导入失败", error.localizedDescription ?: @"复制中断，请检查可用空间后重试。");
                return;
            }
            self->_importStatusLabel.text = [NSString stringWithFormat:@"已导入 %lu 首音频、%lu 个歌词文件",
                (unsigned long)audioCount, (unsigned long)lrcCount];
            NSMutableArray *tracks = [NSMutableArray array];
            for (NSString *path in copied) {
                NSString *relative = [path substringFromIndex:[staging length]];
                NSString *finalPath = [dest stringByAppendingPathComponent:relative];
                if (MSIsSupportedAudioName(finalPath)) [tracks addObject:[MSTrack fromLocalFile:finalPath]];
            }
            [self->_player addTracks:tracks autoplayIfEmpty:YES];
            [self scanMusicDir];
            [self->_playlistTable reloadData];
            [self updatePanel];
            MSShowAlert(@"导入完成", [NSString stringWithFormat:
                @"已复制 %lu 首音频、%lu 个歌词文件到 Documents/Music/%@。\n\n原文件夹未改动，确认软件能播放后即可删除。",
                (unsigned long)audioCount, (unsigned long)lrcCount, [dest lastPathComponent]]);
        });
        if ([source hasPrefix:NSTemporaryDirectory()] && [[source lastPathComponent] hasPrefix:@"mks-import-"]) {
            [fm removeItemAtPath:source error:NULL];
        }
    });
}

- (void)importFolderAtURL:(NSURL *)url {
    if (!url || _importingFolder) return;
    BOOL accessed = NO;
    if ([url respondsToSelector:@selector(startAccessingSecurityScopedResource)]) {
        accessed = [url startAccessingSecurityScopedResource];
    }
    NSString *source = [url path];
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (!source || ![fm fileExistsAtPath:source isDirectory:&isDir] || !isDir) {
        if (accessed) [url stopAccessingSecurityScopedResource];
        MSShowAlert(@"导入失败", @"所选项目不是文件夹。");
        return;
    }
    [self importPreparedDirectory:source folderName:[source lastPathComponent]];
    // importPreparedDirectory 在后台复制完成前需要保留安全作用域访问权限。
    if (accessed) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3600 * NSEC_PER_SEC), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            [url stopAccessingSecurityScopedResource];
        });
    }
}

- (void)importFileURL:(NSURL *)url {
    (void)self.view;
    if (!url) return;
    NSString *srcPath = [url path];
    if (!srcPath || !MSFileExists(srcPath)) return;
    NSString *name = [srcPath lastPathComponent];
    if (!MSIsSupportedAudioName(name)) name = [name stringByAppendingString:@".mp3"];
    NSString *dest = [MSMusicDir() stringByAppendingPathComponent:name];
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:dest]) {
        [fm removeItemAtPath:dest error:NULL];
    }
    NSError *err = nil;
    if (![fm copyItemAtPath:srcPath toPath:dest error:&err]) {
        // 可能源文件已在目标目录
        if (![[srcPath stringByStandardizingPath] isEqualToString:[dest stringByStandardizingPath]]) {
            MSShowAlert(@"导入失败", err.localizedDescription ?: @"无法复制文件");
            return;
        }
    }
    MSTrack *t = [MSTrack fromLocalFile:dest];
    [_player addTracks:@[t] autoplayIfEmpty:YES];
    [_playlistTable reloadData];
    [self updatePanel];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentAtURL:(NSURL *)url {
    if (!url) return;
    if (_pendingUpload) {
        _pendingUpload = NO;
        [self uploadFileAtPath:[url path]];
    } else {
        NSFileManager *fm = [NSFileManager defaultManager];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:[url path] isDirectory:&isDir] && isDir) [self importFolderAtURL:url];
        else [self importFileURL:url];
    }
}
// iOS 11+ 新版回调（编译 SDK 较老未声明，运行时通过方法派发自动命中）
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray *)urls {
    if (_pendingUpload) {
        _pendingUpload = NO;
        NSURL *url = [urls count] > 0 ? (NSURL *)[urls objectAtIndex:0] : nil;
        if (url) [self uploadFileAtPath:[url path]];
        return;
    }
    for (NSURL *url in urls) {
        if (![url isKindOfClass:[NSURL class]]) continue;
        NSFileManager *fm = [NSFileManager defaultManager];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:[url path] isDirectory:&isDir] && isDir) [self importFolderAtURL:url];
        else [self importFileURL:url];
    }
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    _pendingUpload = NO;
}

// ---------------------------------------------------------------- lyrics page

- (void)onLyricMaker {
    MSLyricMakerViewController *vc = [[MSLyricMakerViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)onUploadLyrics {
    MSTrack *t = [_player currentTrack];
    if (!t || ![t isOnlineTrack]) {
        MSShowAlert(@"仅支持在线曲目", @"请先播放一首在线曲目，再上传该曲目的歌词。");
        return;
    }
    if (![_player.online isConfigured]) {
        MSShowAlert(@"未配置服务器", @"请先在“设置”页填写并保存服务器地址。");
        return;
    }
    if (![_player.online isLoggedIn]) {
        MSShowAlert(@"未登录", @"请先在“设置”页登录后上传歌词。");
        return;
    }
    NSString *tid = t.onlineTrackId;
    NSString *prefill = _player.lyrics.rawText ?: @"";
    __weak MSMainViewController *weakSelf = self;
    [MSTextInputViewController presentFrom:self title:@"上传歌词（LRC）" initialText:prefill
                                   onSubmit:^(NSString *text) {
        MSMainViewController *s = weakSelf;
        if (!s) return;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
            NSError *err = nil;
            BOOL ok = [s.player.online uploadLyrics:tid content:text error:&err];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ok) MSShowAlert(@"上传成功", @"歌词已提交，可在“歌词版本”中查看。");
                else MSShowAlert(@"上传失败", err.localizedDescription ?: @"未知错误");
            });
        });
    }];
}

- (void)onLyricVersions {
    MSTrack *t = [_player currentTrack];
    if (!t || ![t isOnlineTrack]) {
        MSShowAlert(@"仅支持在线曲目", @"请先播放一首在线曲目。");
        return;
    }
    if (![_player.online isConfigured]) {
        MSShowAlert(@"未配置服务器", @"请先在“设置”页填写并保存服务器地址。");
        return;
    }
    NSString *tid = t.onlineTrackId;
    _lyricsSourceLabel.text = @"正在获取歌词版本…";
    __weak MSMainViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSMainViewController *s = weakSelf;
        if (!s) return;
        NSError *err = nil;
        NSArray *versions = [s.player.online lyricVersions:tid error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            MSMainViewController *s2 = weakSelf;
            if (!s2) return;
            [s2 reloadLyricsUI];
            if (!versions) {
                MSShowAlert(@"获取版本失败", err.localizedDescription ?: @"未知错误");
                return;
            }
            if ([versions count] == 0) {
                MSShowAlert(@"歌词版本", @"该曲目暂无用户上传的歌词版本。");
                return;
            }
            NSMutableArray *items = [NSMutableArray array];
            for (MSLyricVersion *v in versions) [items addObject:[v displayLine]];
            MSShowChoice(@"歌词版本（赞多优先 · 同赞取最早）", items, ^(NSInteger idx) {
                if (idx < 0 || idx >= (NSInteger)[versions count]) return;
                MSLyricVersion *v = versions[(NSUInteger)idx];
                MSShowChoice(v.displayLine, @[@"使用此版本", @"👍 点赞此版本", @"取消"], ^(NSInteger action) {
                    if (action == 0) [s2 applyVersion:tid version:v];
                    else if (action == 1) [s2 likeVersion:tid version:v];
                });
            });
        });
    });
}

- (void)applyVersion:(NSString *)tid version:(MSLyricVersion *)v {
    __weak MSMainViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSMainViewController *s = weakSelf;
        if (!s) return;
        NSString *content = [s.player.online lyricContentTrackId:tid versionId:v.versionId];
        dispatch_async(dispatch_get_main_queue(), ^{
            MSMainViewController *s2 = weakSelf;
            if (!s2) return;
            if ([MSTrim(content) length] == 0) {
                MSShowAlert(@"歌词为空", @"该版本没有可用的歌词内容。");
                return;
            }
            [s2.player applyLyricsText:content sourceName:[@"在线歌词 · " stringByAppendingString:v.displayLine]];
            MSShowAlert(@"已切换歌词版本", v.displayLine);
        });
    });
}

- (void)likeVersion:(NSString *)tid version:(MSLyricVersion *)v {
    __weak MSMainViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSMainViewController *s = weakSelf;
        if (!s) return;
        NSError *err = nil;
        NSInteger likes = [s.player.online likeLyrics:tid versionId:v.versionId error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!err) MSShowAlert(@"点赞成功", [NSString stringWithFormat:@"当前赞数：%ld", (long)likes]);
            else MSShowAlert(@"点赞失败", err.localizedDescription ?: @"未知错误");
        });
    });
}

// ---------------------------------------------------------------- library / search

- (void)onLibraryRefresh {
    [self reloadLibrary];
}
- (void)reloadLibrary {
    if (![_player.online isConfigured]) {
        _libraryStatusLabel.text = @"请先在设置页填写服务器地址";
        return;
    }
    _libraryStatusLabel.text = @"正在获取曲库…";
    __weak MSMainViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSMainViewController *s = weakSelf;
        if (!s) return;
        NSError *err = nil;
        NSArray *tracks = [s.player.online library:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            MSMainViewController *s2 = weakSelf;
            if (!s2) return;
            if (tracks) {
                s2.libraryTracks = tracks;
                s2.libraryStatusLabel.text = [NSString stringWithFormat:@"共 %lu 首 · 点击条目加载整库并播放", (unsigned long)[tracks count]];
            } else {
                s2.libraryTracks = @[];
                s2.libraryStatusLabel.text = err.localizedDescription ?: @"获取失败";
            }
            [s2.libraryTable reloadData];
        });
    });
}

- (void)onSearch {
    NSString *q = MSTrim(_searchField.text);
    if ([q length] == 0) { MSShowAlert(@"搜索", @"请输入关键词。"); return; }
    if (![_player.online isConfigured]) { MSShowAlert(@"未配置服务器", @"请先在设置页填写并保存服务器地址。"); return; }
    _searchStatusLabel.text = @"搜索中…";
    __weak MSMainViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSMainViewController *s = weakSelf;
        if (!s) return;
        NSError *err = nil;
        NSArray *res = [s.player.online search:q error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            MSMainViewController *s2 = weakSelf;
            if (!s2) return;
            if (res) {
                s2.searchResults = res;
                s2.searchStatusLabel.text = [NSString stringWithFormat:@"找到 %lu 首（点击结果选择操作）", (unsigned long)[res count]];
            } else {
                s2.searchResults = @[];
                s2.searchStatusLabel.text = err.localizedDescription ?: @"搜索失败";
            }
            [s2.searchTable reloadData];
        });
    });
}

- (void)downloadAndAdd:(MSOnlineTrack *)ot {
    _searchStatusLabel.text = @"正在下载…";
    __weak MSMainViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSMainViewController *s = weakSelf;
        if (!s) return;
        NSError *err = nil;
        NSString *file = [s.player.online downloadTrack:ot reuseCache:YES error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            MSMainViewController *s2 = weakSelf;
            if (!s2) return;
            if (!file) {
                s2.searchStatusLabel.text = err.localizedDescription ?: @"下载失败";
                MSShowAlert(@"下载失败", err.localizedDescription ?: @"未知错误");
                return;
            }
            MSTrack *t = [MSTrack fromLocalFile:file];
            t.title = ot.title;
            t.artist = ot.artist;
            t.album = ot.album;
            t.hasArtwork = ot.hasArtwork;
            [s2.player addTracks:@[t] autoplayIfEmpty:YES];
            s2.searchStatusLabel.text = [@"已加入播放列表：" stringByAppendingString:ot.title];
            [s2.playlistTable reloadData];
        });
    });
}

// ---------------------------------------------------------------- upload

- (void)onPickUpload {
    if (![_player.online isConfigured]) { MSShowAlert(@"未配置服务器", @"请先在设置页填写并保存服务器地址。"); return; }
    if (![_player.online isLoggedIn]) { MSShowAlert(@"未登录", @"请先在设置页登录后上传音乐。"); return; }
    _pendingUpload = YES;
    if (NSClassFromString(@"UIDocumentPickerViewController")) {
        UIDocumentPickerViewController *dp = [[UIDocumentPickerViewController alloc]
            initWithDocumentTypes:@[@"public.audio"] inMode:UIDocumentPickerModeImport];
        dp.delegate = self;
        [self presentViewController:dp animated:YES completion:nil];
    } else {
        _pendingUpload = NO;
        MSShowAlert(@"iOS 7 上传", @"请先把音乐放入 Documents/Music，然后在此版本暂不支持选取上传（iOS 8+ 支持文档选择器）。");
    }
}

- (void)uploadFileAtPath:(NSString *)path {
    if (!path || !MSFileExists(path)) { _uploadStatusLabel.text = @"无法读取所选文件"; return; }
    _uploadStatusLabel.text = [NSString stringWithFormat:@"正在上传：%@", [path lastPathComponent]];
    __weak MSMainViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        MSMainViewController *s = weakSelf;
        if (!s) return;
        NSError *err = nil;
        BOOL ok = [s.player.online uploadTrackPath:path error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            MSMainViewController *s2 = weakSelf;
            if (!s2) return;
            if (ok) {
                s2.uploadStatusLabel.text = [@"上传成功，已进入待审核列表：" stringByAppendingString:[path lastPathComponent]];
                MSShowAlert(@"上传成功", @"音乐已提交，等待服务器审核。");
            } else {
                s2.uploadStatusLabel.text = err.localizedDescription ?: @"上传失败";
                MSShowAlert(@"上传失败", err.localizedDescription ?: @"未知错误");
            }
        });
    });
}

// ---------------------------------------------------------------- plugins

- (void)onPluginRefresh {
    [self updatePluginsUI];
}
- (void)onPluginLoad {
    [_plugins refreshFiles];
    if ([_plugins.pluginFiles count] == 0) {
        [self updatePluginsUI];
        MSShowAlert(@"没有插件", @"插件目录为空：请将 .js 插件放入 Documents/plugins 后点击刷新。");
        return;
    }
    NSString *names = [[_plugins.pluginFiles valueForKeyPath:@"lastPathComponent"] componentsJoinedByString:@"、"];
    NSString *msg = [NSString stringWithFormat:@"即将加载插件：%@\n\n安全警告：第三方脚本将以与主程序相同的权限运行，可能读取文件、访问网络或修改设置。仅加载你信任的插件。", names];
    __weak MSMainViewController *weakSelf = self;
    MSShowChoice(msg, @[@"我已了解风险，继续加载", @"取消"], ^(NSInteger idx) {
        if (idx != 0) return;
        MSMainViewController *s = weakSelf;
        if (!s) return;
        [s.plugins unloadAll];
        NSString *log = [s.plugins loadAll];
        [s updatePluginsUI];
        MSShowAlert(@"插件加载结果", log);
    });
}
- (void)onPluginUnload {
    [_plugins unloadAll];
    [self updatePluginsUI];
}
- (void)onPluginButton:(UIButton *)sender {
    [_plugins invokeButtonAtIndex:sender.tag];
    [self updatePluginsUI];
    [self updatePanel];
}

// ---------------------------------------------------------------- settings actions

- (void)ensureServerFromField {
    [_player ensureServer:_serverField.text];
    _serverField.text = MSTrim(_serverField.text);
}
- (void)onTestConn {
    [self ensureServerFromField];
    _loginStatusLabel.text = @"正在测试连接…";
    __weak MSMainViewController *weakSelf = self;
    [_player testConnection:^(NSString *message, BOOL ok) {
        MSMainViewController *s = weakSelf;
        if (s) s.loginStatusLabel.text = message;
    }];
}
- (void)onLogin {
    [self ensureServerFromField];
    NSString *u = MSTrim(_userField.text), *p = _passField.text ?: @"";
    if ([u length] == 0 || [p length] == 0) { MSShowAlert(@"登录", @"请输入用户名和密码。"); return; }
    _loginStatusLabel.text = @"正在登录…";
    __weak MSMainViewController *weakSelf = self;
    [_player performLogin:u password:p completion:^(NSString *message, BOOL ok) {
        MSMainViewController *s = weakSelf;
        if (!s) return;
        s.loginStatusLabel.text = message;
        if (ok) s.passField.text = @"";
        [s refreshSettingsUI];
    }];
}
- (void)onRegister {
    [self ensureServerFromField];
    NSString *u = MSTrim(_userField.text), *p = _passField.text ?: @"";
    if ([u length] == 0 || [p length] == 0) { MSShowAlert(@"注册", @"请输入用户名和密码。"); return; }
    _loginStatusLabel.text = @"正在注册…";
    __weak MSMainViewController *weakSelf = self;
    [_player performRegister:u password:p completion:^(NSString *message, BOOL ok) {
        MSMainViewController *s = weakSelf;
        if (!s) return;
        s.loginStatusLabel.text = message;
        if (ok) s.passField.text = @"";
        [s refreshSettingsUI];
    }];
}
- (void)onLogout {
    [_player logout];
    _loginStatusLabel.text = @"已退出登录";
    _passField.text = @"";
}
- (void)onVolumeChanged {
    [_player setVolumePercent:(NSInteger)lroundf(_volumeSlider.value * 100.0f)];
}
- (void)onSnapChanged {
    _settings.snapEnabled = _snapSwitch.on;
}
- (void)onSaveSettings {
    [self ensureServerFromField];
    _settings.volumePercent = (NSInteger)lroundf(_volumeSlider.value * 100.0f);
    _settings.snapEnabled = _snapSwitch.on;
    [[MSPlayerEngine shared] setVolumePercent:_settings.volumePercent];
    [self refreshSettingsUI];
    MSShowAlert(@"已保存", @"服务器地址、音量与悬浮球缩略设置已保存。");
}

// ---------------------------------------------------------------- tables

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (tableView.tag == 1) return (NSInteger)[_player.playlist count];
    if (tableView.tag == 2) return (NSInteger)[_player.lyrics.lines count];
    if (tableView.tag == 3) return (NSInteger)[_libraryTracks count];
    if (tableView.tag == 4) return (NSInteger)[_searchResults count];
    return 0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"cell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.textLabel.numberOfLines = 1;
    cell.detailTextLabel.text = @"";
    cell.backgroundColor = [UIColor whiteColor];
    NSInteger row = indexPath.row;
    if (tableView.tag == 1) {
        MSTrack *t = _player.playlist[(NSUInteger)row];
        cell.textLabel.text = [t displayTitle];
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        NSString *detail = [t displayArtist];
        if ([t.codec length] > 0) detail = [detail length] > 0 ? [NSString stringWithFormat:@"%@ · %@ · %@", detail, t.codec, MSFormatTime(t.durationSec)] : t.codec;
        if ([detail length] == 0) detail = [t isOnlineTrack] ? @"在线曲目" : @"本地曲目";
        cell.detailTextLabel.text = detail;
        cell.detailTextLabel.textColor = [UIColor grayColor];
        cell.accessoryType = ((NSInteger)row == _player.currentIndex) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    } else if (tableView.tag == 2) {
        MSLyricLine *l = _player.lyrics.lines[(NSUInteger)row];
        cell.textLabel.text = l.text;
        cell.textLabel.font = ((NSInteger)row == _highlightLyricRow) ? [UIFont boldSystemFontOfSize:13] : [UIFont systemFontOfSize:13];
        cell.textLabel.textColor = (l.timeMs < 0) ? [UIColor grayColor] :
            (((NSInteger)row == _highlightLyricRow) ? [UIColor colorWithRed:0.15 green:0.40 blue:0.75 alpha:1] : [UIColor colorWithWhite:0.2 alpha:1]);
        cell.detailTextLabel.text = @"";
        cell.backgroundColor = ((NSInteger)row == _highlightLyricRow) ? [UIColor colorWithRed:0.90 green:0.95 blue:1.0 alpha:1] : [UIColor whiteColor];
    } else if (tableView.tag == 3) {
        MSOnlineTrack *ot = _libraryTracks[(NSUInteger)row];
        cell.textLabel.text = ot.title;
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        NSMutableArray *parts = [NSMutableArray array];
        if ([ot.artist length] > 0) [parts addObject:ot.artist];
        if ([ot.album length] > 0) [parts addObject:ot.album];
        if ([ot.duration length] > 0) [parts addObject:ot.duration];
        cell.detailTextLabel.text = [parts componentsJoinedByString:@" · "];
        cell.detailTextLabel.textColor = [UIColor grayColor];
    } else if (tableView.tag == 4) {
        MSOnlineTrack *ot = _searchResults[(NSUInteger)row];
        cell.textLabel.text = ot.title;
        cell.textLabel.font = [UIFont systemFontOfSize:14];
        cell.detailTextLabel.text = [ot displayLine];
        cell.detailTextLabel.textColor = [UIColor grayColor];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger row = indexPath.row;
    if (tableView.tag == 1) {
        [_player playIndex:row manual:YES];
    } else if (tableView.tag == 2) {
        if (row >= 0 && row < (NSInteger)[_player.lyrics.lines count]) {
            MSLyricLine *l = _player.lyrics.lines[(NSUInteger)row];
            if (l.timeMs >= 0) [_player seekTo:(double)l.timeMs / 1000.0];
        }
    } else if (tableView.tag == 3) {
        if (row >= 0 && row < (NSInteger)[_libraryTracks count]) {
            [_player loadOnlineLibrary:_libraryTracks startAt:row];
            [self switchToPage:kPagePlaylist];
        }
    } else if (tableView.tag == 4) {
        if (row < 0 || row >= (NSInteger)[_searchResults count]) return;
        MSOnlineTrack *ot = _searchResults[(NSUInteger)row];
        __weak MSMainViewController *weakSelf = self;
        MSShowChoice(ot.displayLine ?: @"选择操作", @[@"流式播放", @"下载并加入播放列表", @"取消"], ^(NSInteger idx) {
            MSMainViewController *s = weakSelf;
            if (!s) return;
            if (idx == 0) {
                [s.player playStreamTrack:ot];
                [s updatePanel];
            } else if (idx == 1) {
                [s downloadAndAdd:ot];
            }
        });
    }
}

// ---------------------------------------------------------------- text field delegate

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    if (textField == _searchField) {
        [textField resignFirstResponder];
        [self onSearch];
    }
    return YES;
}

- (BOOL)canBecomeFirstResponder { return YES; }
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self becomeFirstResponder];
}
- (void)remoteControlReceivedWithEvent:(UIEvent *)event {
    if (event.type != UIEventTypeRemoteControl) return;
    switch (event.subtype) {
        case UIEventSubtypeRemoteControlPlay: [_player resume]; break;
        case UIEventSubtypeRemoteControlPause: [_player pause]; break;
        case UIEventSubtypeRemoteControlTogglePlayPause: [_player togglePlayPause]; break;
        case UIEventSubtypeRemoteControlNextTrack: [_player playNextManual]; break;
        case UIEventSubtypeRemoteControlPreviousTrack: [_player playPrev]; break;
        default: break;
    }
}
@end
