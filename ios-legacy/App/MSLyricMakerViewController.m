#import "MSLyricMakerViewController.h"
#import "MSPlayerEngine.h"
#import "MSLyrics.h"
#import "MSUtilities.h"
#import "MSPlaybackLogic.h"
#import "MSUI.h"
#import <QuartzCore/QuartzCore.h>

static MSLyricLine *MSCopyLine(MSLyricLine *l) {
    return [MSLyricLine lineWithTime:l.timeMs text:l.text];
}

@interface MSLyricMakerViewController () <UITableViewDataSource, UITableViewDelegate, MSPlayerEngineListener> {
    NSMutableArray<MSLyricLine *> *_lines;
    NSMutableArray *_undoStack;
    NSInteger _selected;
}
@property (nonatomic, strong) UILabel *posLabel;
@property (nonatomic, strong) UITextField *inputField;
@property (nonatomic, strong) UIButton *addButton;
@property (nonatomic, strong) UIButton *passButton;
@property (nonatomic, strong) UIButton *stampButton;
@property (nonatomic, strong) UIButton *playButton;
@property (nonatomic, strong) UIButton *undoButton;
@property (nonatomic, strong) UIButton *deleteButton;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UITableView *table;
@end

@implementation MSLyricMakerViewController

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) self.title = @"歌词制作器";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if ([self respondsToSelector:@selector(edgesForExtendedLayout)])
        self.edgesForExtendedLayout = UIRectEdgeNone;
    self.view.backgroundColor = [UIColor whiteColor];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭" style:UIBarButtonItemStyleBordered
                                                                             target:self action:@selector(onClose)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存 LRC" style:UIBarButtonItemStyleDone
                                                                              target:self action:@selector(onSave)];

    _lines = [NSMutableArray array];
    _undoStack = [NSMutableArray array];
    _selected = -1;
    MSLyrics *lyr = [MSPlayerEngine shared].lyrics;
    for (MSLyricLine *l in lyr.lines) {
        MSLyricLine *c = MSCopyLine(l);
        if (!lyr.timed) c.timeMs = -1;
        [_lines addObject:c];
    }
    if ([_lines count] > 0) _selected = 0;

    _posLabel = [[UILabel alloc] init];
    _posLabel.font = [UIFont systemFontOfSize:13];
    _posLabel.textColor = [UIColor darkGrayColor];
    _posLabel.text = @"00:00 / 00:00";
    [self.view addSubview:_posLabel];

    _inputField = [[UITextField alloc] init];
    _inputField.borderStyle = UITextBorderStyleRoundedRect;
    _inputField.placeholder = @"输入歌词行（可一次粘贴多行）";
    _inputField.font = [UIFont systemFontOfSize:13];
    [self.view addSubview:_inputField];

    _addButton = [self button:@"添加行" action:@selector(onAdd)];
    [self.view addSubview:_addButton];

    _passButton = [self button:@"第二遍" action:@selector(onSecondPass)];
    _stampButton = [self button:@"打轴" action:@selector(onStamp)];
    _playButton = [self button:@"播放" action:@selector(onPlayPause)];
    _undoButton = [self button:@"撤销" action:@selector(onUndo)];
    _deleteButton = [self button:@"删除" action:@selector(onDelete)];
    [self.view addSubview:_passButton];
    [self.view addSubview:_stampButton];
    [self.view addSubview:_playButton];
    [self.view addSubview:_undoButton];
    [self.view addSubview:_deleteButton];

    _hintLabel = [[UILabel alloc] init];
    _hintLabel.font = [UIFont systemFontOfSize:11];
    _hintLabel.textColor = [UIColor grayColor];
    _hintLabel.numberOfLines = 2;
    _hintLabel.text = @"第一遍录入歌词；第二遍播放时选中未打轴行点“打轴”，点击已打轴行可试听。";
    [self.view addSubview:_hintLabel];

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.dataSource = self;
    _table.delegate = self;
    _table.rowHeight = 40;
    [self.view addSubview:_table];

    MSPlayerEngine *p = [MSPlayerEngine shared];
    [p addListener:self];
    [self layout];
    [self refreshPlay];
    [self updatePos];
}

- (void)dealloc {
    [[MSPlayerEngine shared] removeListener:self];
}

- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor darkGrayColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:12];
    b.layer.borderColor = [UIColor colorWithWhite:0.8 alpha:1].CGColor;
    b.layer.borderWidth = 1;
    b.layer.cornerRadius = 6;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layout];
}

- (void)layout {
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    if (w <= 0) return;
    _posLabel.frame = CGRectMake(12, 8, w - 24, 20);
    _inputField.frame = CGRectMake(10, 32, w - 10 - 10 - 76, 32);
    _addButton.frame = CGRectMake(w - 10 - 74, 32, 74, 32);
    CGFloat gap = 4, bw = (w - 20 - gap * 4) / 5.0;
    _passButton.frame = CGRectMake(10, 70, bw, 34);
    _stampButton.frame = CGRectMake(10 + (bw + gap), 70, bw, 34);
    _playButton.frame = CGRectMake(10 + (bw + gap) * 2, 70, bw, 34);
    _undoButton.frame = CGRectMake(10 + (bw + gap) * 3, 70, bw, 34);
    _deleteButton.frame = CGRectMake(10 + (bw + gap) * 4, 70, bw, 34);
    _hintLabel.frame = CGRectMake(10, 106, w - 20, 28);
    _table.frame = CGRectMake(0, 138, w, MAX(0, h - 138));
}

- (void)pushUndo {
    NSMutableArray *snap = [NSMutableArray array];
    for (MSLyricLine *l in _lines) [snap addObject:MSCopyLine(l)];
    [_undoStack addObject:snap];
    NSInteger oldSel = _selected;
    [_undoStack addObject:@(oldSel)];
    if ([_undoStack count] > 80) [_undoStack removeObjectsInRange:NSMakeRange(0, 2)];
}

- (BOOL)anyUntimed {
    for (MSLyricLine *l in _lines) if (l.timeMs < 0) return YES;
    return NO;
}

- (void)onAdd {
    NSString *raw = _inputField.text;
    NSArray *parts = MSSplitPlainLyricLines(raw);
    if ([parts count] == 0) return;
    [self pushUndo];
    NSInteger first = (NSInteger)[_lines count];
    for (NSString *line in parts) {
        [_lines addObject:[MSLyricLine lineWithTime:-1 text:line]];
    }
    _selected = first;
    _inputField.text = @"";
    [_table reloadData];
    [self scrollToSelected];
}

- (void)onSecondPass {
    if ([_lines count] == 0) { MSShowAlert(@"歌词为空", @"请先在输入框录入歌词行。"); return; }
    NSInteger first = -1;
    for (NSInteger i = 0; i < (NSInteger)[_lines count]; i++) {
        if (_lines[(NSUInteger)i].timeMs < 0) { first = i; break; }
    }
    _selected = first >= 0 ? first : 0;
    MSPlayerEngine *p = [MSPlayerEngine shared];
    if (!p.isPlaying) [p togglePlayPause];
    if (first < 0) _hintLabel.text = @"所有行都已打轴，可修改后保存 LRC。";
    else _hintLabel.text = @"第二遍：播放中，选中未打轴行点“打轴”记录当前位置。";
    [_table reloadData];
    [self scrollToSelected];
}

- (void)onStamp {
    if (_selected < 0 || _selected >= (NSInteger)[_lines count]) {
        MSShowAlert(@"未选中行", @"请先点击一行歌词。");
        return;
    }
    [self pushUndo];
    MSPlayerEngine *p = [MSPlayerEngine shared];
    NSInteger ms = (NSInteger)(p.position * 1000.0 + 0.5);
    if (ms < 0) ms = 0;
    _lines[(NSUInteger)_selected].timeMs = ms;
    NSInteger next = -1;
    for (NSInteger i = _selected + 1; i < (NSInteger)[_lines count]; i++) {
        if (_lines[(NSUInteger)i].timeMs < 0) { next = (NSInteger)i; break; }
    }
    if (next < 0) {
        for (NSInteger i = 0; i < (NSInteger)[_lines count]; i++) {
            if (_lines[(NSUInteger)i].timeMs < 0) { next = i; break; }
        }
    }
    _selected = next >= 0 ? next : _selected;
    [_table reloadData];
    if (next >= 0) [self scrollToSelected];
    else _hintLabel.text = @"全部行已打轴，可保存 LRC。";
}

- (void)onPlayPause {
    [[MSPlayerEngine shared] togglePlayPause];
    [self refreshPlay];
}

- (void)refreshPlay {
    [_playButton setTitle:([MSPlayerEngine shared].isPlaying ? @"暂停" : @"播放") forState:UIControlStateNormal];
}

- (void)onUndo {
    if ([_undoStack count] < 2) { MSShowAlert(@"无法撤销", @"没有可撤销的操作。"); return; }
    NSNumber *sel = [_undoStack lastObject];
    NSArray *snap = _undoStack[[_undoStack count] - 2];
    [_undoStack removeLastObject];
    [_undoStack removeLastObject];
    [_lines removeAllObjects];
    for (MSLyricLine *l in snap) [_lines addObject:MSCopyLine(l)];
    _selected = [sel integerValue];
    if (_selected >= (NSInteger)[_lines count]) _selected = (NSInteger)[_lines count] - 1;
    [_table reloadData];
    [self scrollToSelected];
}

- (void)onDelete {
    if (_selected < 0 || _selected >= (NSInteger)[_lines count]) return;
    [self pushUndo];
    [_lines removeObjectAtIndex:(NSUInteger)_selected];
    if (_selected >= (NSInteger)[_lines count]) _selected = (NSInteger)[_lines count] - 1;
    [_table reloadData];
    [self scrollToSelected];
}

- (void)onSave {
    if ([_lines count] == 0) { MSShowAlert(@"歌词为空", @"没有可保存的内容。"); return; }
    if ([self anyUntimed]) {
        __weak MSLyricMakerViewController *weakSelf = self;
        MSShowChoice(@"仍有未打轴的行，仍要保存吗？", @[@"仍然保存", @"取消"], ^(NSInteger idx) {
            if (idx == 0) [weakSelf doSave];
        });
        return;
    }
    [self doSave];
}

- (void)doSave {
    NSMutableString *out = [NSMutableString string];
    for (MSLyricLine *l in _lines) {
        if (l.timeMs >= 0) {
            [out appendString:MSFormatTimestamp(l.timeMs)];
            [out appendString:l.text ?: @""];
            [out appendString:@"\r\n"];
        } else {
            [out appendString:l.text ?: @""];
            [out appendString:@"\r\n"];
        }
    }
    NSString *path = [[MSPlayerEngine shared] saveLrc:out];
    if (path) {
        _hintLabel.text = [@"已保存：" stringByAppendingString:path];
        [[MSPlayerEngine shared] reloadLyricsForCurrent];
        MSShowAlert(@"歌词已保存", path);
    } else {
        MSShowAlert(@"保存失败", @"无法写入歌词文件（请检查存储空间与权限）。");
    }
}

- (void)onClose {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)scrollToSelected {
    if (_selected < 0 || _selected >= (NSInteger)[_lines count]) return;
    [_table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:_selected inSection:0]
                  atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
}

- (void)updatePos {
    MSPlayerEngine *p = [MSPlayerEngine shared];
    _posLabel.text = [NSString stringWithFormat:@"%@ / %@    当前位置：%.2f s",
                      MSFormatTime(p.position), MSFormatTime(p.duration), p.position];
}

// ---------------------------------------------------------------- table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[_lines count];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cid = @"maker";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    MSLyricLine *l = _lines[(NSUInteger)indexPath.row];
    cell.textLabel.font = [UIFont systemFontOfSize:14];
    cell.textLabel.text = l.text;
    cell.textLabel.numberOfLines = 1;
    if (l.timeMs >= 0) {
        cell.detailTextLabel.text = MSFormatTimestamp(l.timeMs);
        cell.detailTextLabel.textColor = [UIColor colorWithRed:0.23 green:0.43 blue:0.65 alpha:1];
    } else {
        cell.detailTextLabel.text = @"未打轴";
        cell.detailTextLabel.textColor = [UIColor grayColor];
    }
    cell.backgroundColor = ((NSInteger)indexPath.row == _selected) ? [UIColor colorWithRed:0.90 green:0.95 blue:1.0 alpha:1] : [UIColor whiteColor];
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    _selected = indexPath.row;
    MSLyricLine *l = _lines[(NSUInteger)indexPath.row];
    if (l.timeMs >= 0) {
        // 点击已打轴行：跳到该时间试听
        [[MSPlayerEngine shared] seekTo:(double)l.timeMs / 1000.0];
    }
    [tableView reloadData];
}

// ---------------------------------------------------------------- player listener

- (void)playerProgressChangedPosition:(double)position duration:(double)duration {
    [self updatePos];
}
- (void)playerStateChanged {
    [self refreshPlay];
}
- (void)playerTrackChanged {
    // 当前曲目变化时保留制作器内容
}
@end
