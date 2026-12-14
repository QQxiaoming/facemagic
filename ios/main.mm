#import <UIKit/UIKit.h>
#import <Photos/Photos.h>
#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <AVKit/AVKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "FaceProcessor.h"
#import "TemplateStore.h"

static NSString *const FaceComputeModeDefaultsKey = @"FaceComputeMode";

@interface GlassPanel : UIVisualEffectView
@end

@implementation GlassPanel
- (instancetype)init {
    self = [super initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    if (self) {
        self.layer.cornerRadius = 20;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 0.5;
        self.clipsToBounds = YES;
        [self updateBorder];
    }
    return self;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self updateBorder];
}

- (void)updateBorder {
    UIColor *color = [UIColor.separatorColor resolvedColorWithTraitCollection:self.traitCollection];
    self.layer.borderColor = color.CGColor;
}
@end

@interface ImageBackdropView : UIView
- (void)setImage:(UIImage *)image;
@end

@implementation ImageBackdropView {
    UIImageView *_imageView;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        self.backgroundColor = UIColor.blackColor;
        self.clipsToBounds = YES;
        _imageView = [UIImageView new];
        _imageView.contentMode = UIViewContentModeScaleAspectFill;
        _imageView.clipsToBounds = YES;
        [_imageView setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                    forAxis:UILayoutConstraintAxisVertical];
        [_imageView setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                    forAxis:UILayoutConstraintAxisHorizontal];
        _imageView.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_imageView];
        UIVisualEffectView *blur = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];
        blur.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:blur];
        UIView *scrim = [UIView new];
        scrim.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.18];
        scrim.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:scrim];
        [NSLayoutConstraint activateConstraints:@[
            [_imageView.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_imageView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [_imageView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_imageView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [blur.topAnchor constraintEqualToAnchor:self.topAnchor],
            [blur.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [blur.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [blur.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [scrim.topAnchor constraintEqualToAnchor:self.topAnchor],
            [scrim.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [scrim.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [scrim.trailingAnchor constraintEqualToAnchor:self.trailingAnchor]
        ]];
    }
    return self;
}

- (void)setImage:(UIImage *)image {
    _imageView.image = image;
}
@end

@interface PhotoCard : UIControl
- (instancetype)initWithTitle:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol;
- (void)setPhoto:(UIImage *)photo;
- (void)setVideoURL:(NSURL *)url;
- (void)setVideoPreviewActive:(BOOL)active;
- (void)setExpandedLayout:(BOOL)expanded;
@end

@implementation PhotoCard {
    NSString *_photoTitle;
    UIImageView *_photoView;
    UIView *_placeholder;
    UIView *_preview;
    NSURL *_selectedVideoURL;
    BOOL _videoPreviewActive;
    AVQueuePlayer *_videoPlayer;
    AVPlayerLooper *_videoLooper;
    AVPlayerLayer *_videoLayer;
    GlassPanel *_panel;
    NSLayoutConstraint *_previewHeight;
}

- (instancetype)initWithTitle:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _photoTitle = [title copy];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityHint = @"轻点选择或更换照片。";

    _panel = [GlassPanel new];
    _panel.userInteractionEnabled = NO;
    _panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_panel];
    [NSLayoutConstraint activateConstraints:@[
        [_panel.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_panel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_panel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_panel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor]
    ]];

    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_panel.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:_panel.contentView.topAnchor constant:10],
        [stack.bottomAnchor constraintEqualToAnchor:_panel.contentView.bottomAnchor constant:-14],
        [stack.leadingAnchor constraintEqualToAnchor:_panel.contentView.leadingAnchor constant:10],
        [stack.trailingAnchor constraintEqualToAnchor:_panel.contentView.trailingAnchor constant:-10]
    ]];

    _preview = [UIView new];
    _preview.backgroundColor = [UIColor.tertiarySystemFillColor colorWithAlphaComponent:0.65];
    _preview.layer.cornerRadius = 14;
    _preview.layer.cornerCurve = kCACornerCurveContinuous;
    _preview.clipsToBounds = YES;
    _previewHeight = [_preview.heightAnchor constraintEqualToConstant:180];
    _previewHeight.active = YES;
    [stack addArrangedSubview:_preview];

    _photoView = [UIImageView new];
    _photoView.contentMode = UIViewContentModeScaleAspectFit;
    _photoView.translatesAutoresizingMaskIntoConstraints = NO;
    [_preview addSubview:_photoView];
    [NSLayoutConstraint activateConstraints:@[
        [_photoView.topAnchor constraintEqualToAnchor:_preview.topAnchor],
        [_photoView.bottomAnchor constraintEqualToAnchor:_preview.bottomAnchor],
        [_photoView.leadingAnchor constraintEqualToAnchor:_preview.leadingAnchor],
        [_photoView.trailingAnchor constraintEqualToAnchor:_preview.trailingAnchor]
    ]];

    UIStackView *placeholder = [UIStackView new];
    placeholder.axis = UILayoutConstraintAxisVertical;
    placeholder.alignment = UIStackViewAlignmentCenter;
    placeholder.spacing = 8;
    placeholder.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    icon.tintColor = UIColor.systemIndigoColor;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleTitle2];
    UILabel *prompt = [UILabel new];
    prompt.text = @"添加照片";
    prompt.textColor = UIColor.secondaryLabelColor;
    prompt.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    prompt.adjustsFontForContentSizeCategory = YES;
    [placeholder addArrangedSubview:icon];
    [placeholder addArrangedSubview:prompt];
    [_preview addSubview:placeholder];
    [NSLayoutConstraint activateConstraints:@[
        [placeholder.centerXAnchor constraintEqualToAnchor:_preview.centerXAnchor],
        [placeholder.centerYAnchor constraintEqualToAnchor:_preview.centerYAnchor],
        [placeholder.leadingAnchor constraintGreaterThanOrEqualToAnchor:_preview.leadingAnchor constant:8],
        [placeholder.trailingAnchor constraintLessThanOrEqualToAnchor:_preview.trailingAnchor constant:-8]
    ]];
    _placeholder = placeholder;

    UILabel *titleLabel = [UILabel new];
    titleLabel.text = title;
    titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    titleLabel.adjustsFontForContentSizeCategory = YES;
    titleLabel.numberOfLines = 0;
    UILabel *detailLabel = [UILabel new];
    detailLabel.text = detail;
    detailLabel.textColor = UIColor.secondaryLabelColor;
    detailLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    detailLabel.adjustsFontForContentSizeCategory = YES;
    detailLabel.numberOfLines = 0;
    [stack addArrangedSubview:titleLabel];
    [stack addArrangedSubview:detailLabel];
    [stack setCustomSpacing:2 afterView:titleLabel];
    [self setPhoto:nil];
    return self;
}

- (void)setPhoto:(UIImage *)photo {
    [self stopVideoPreview];
    _selectedVideoURL = nil;
    _photoView.image = photo;
    _photoView.hidden = NO;
    _placeholder.hidden = photo != nil;
    self.accessibilityLabel = _photoTitle;
    self.accessibilityValue = photo ? @"已选择照片" : @"未选择照片";
}

- (void)setVideoURL:(NSURL *)url {
    [self stopVideoPreview];
    _selectedVideoURL = url;
    _photoView.image = [UIImage systemImageNamed:@"video.fill"];
    _photoView.tintColor = UIColor.systemIndigoColor;
    _photoView.hidden = NO;
    _placeholder.hidden = YES;
    self.accessibilityLabel = _photoTitle;
    self.accessibilityValue = @"已选择视频";
    [self updateVideoPreview];
}

- (void)setVideoPreviewActive:(BOOL)active {
    _videoPreviewActive = active;
    [self updateVideoPreview];
}

- (void)setExpandedLayout:(BOOL)expanded {
    _previewHeight.constant = expanded ? 260 : 180;
}

- (void)updateVideoPreview {
    if (!_videoPreviewActive || !_selectedVideoURL) {
        [self stopVideoPreview];
        return;
    }
    if (_videoPlayer) return;
    _photoView.hidden = YES;
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:_selectedVideoURL];
    _videoPlayer = [AVQueuePlayer queuePlayerWithItems:@[]];
    _videoPlayer.muted = YES;
    _videoLooper = [AVPlayerLooper playerLooperWithPlayer:_videoPlayer templateItem:item];
    _videoLayer = [AVPlayerLayer playerLayerWithPlayer:_videoPlayer];
    _videoLayer.videoGravity = AVLayerVideoGravityResizeAspect;
    _videoLayer.frame = _preview.bounds;
    [_preview.layer insertSublayer:_videoLayer atIndex:0];
    [_videoPlayer play];
    self.accessibilityValue = @"已选择视频，正在静音预览";
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _videoLayer.frame = _preview.bounds;
}

- (void)stopVideoPreview {
    [_videoPlayer pause];
    [_videoLooper disableLooping];
    [_videoPlayer removeAllItems];
    _videoLayer.player = nil;
    [_videoLayer removeFromSuperlayer];
    _videoLayer = nil;
    _videoLooper = nil;
    _videoPlayer = nil;
    if (_selectedVideoURL) {
        _photoView.hidden = NO;
        self.accessibilityValue = @"已选择视频";
    }
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    _panel.contentView.backgroundColor = highlighted ? UIColor.tertiarySystemFillColor : UIColor.clearColor;
}
@end

@interface TemplateViewController : UITableViewController
- (instancetype)initWithDirectory:(NSURL *)directory onSelect:(void (^)(UIImage *))onSelect;
@end

@implementation TemplateViewController {
    NSArray<NSURL *> *_urls;
    NSURL *_directory;
    NSString *_loadError;
    void (^_onSelect)(UIImage *);
    dispatch_queue_t _thumbnailQueue;
}

- (instancetype)initWithDirectory:(NSURL *)directory onSelect:(void (^)(UIImage *))onSelect {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _directory = directory;
        _onSelect = [onSelect copy];
        _thumbnailQueue = dispatch_queue_create("com.facemagic.template-thumbnails", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"模板人脸";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 76;
    self.tableView.tableFooterView = [UIView new];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationDidBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadTemplates];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    if (self.isViewLoaded && self.view.window) [self reloadTemplates];
}

- (void)reloadTemplates {
    NSError *error = nil;
    NSArray<NSURL *> *urls = [TemplateStore imageURLsInDirectory:_directory error:&error];
    _urls = urls;
    _loadError = urls ? nil : (error.localizedDescription ?: @"未知错误");
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _urls.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return _loadError ? @"无法读取模板" : (_urls.count ? @"选择一张模板照片" : @"暂无模板照片");
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
#if TARGET_OS_MACCATALYST
    return _loadError ?: [NSString stringWithFormat:@"在访达中将照片放入以下文件夹后，返回此处查看：\n%@", _directory.path];
#else
    return _loadError ?: @"在“文件”App 的 FaceMagic › Templates 文件夹中添加照片后，返回此处查看。";
#endif
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"Template";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    NSURL *url = _urls[indexPath.row];
    UIListContentConfiguration *content = [UIListContentConfiguration cellConfiguration];
    content.text = url.lastPathComponent.stringByDeletingPathExtension;
    content.secondaryText = url.lastPathComponent;
    content.image = [UIImage systemImageNamed:@"person.crop.square"];
    content.imageProperties.maximumSize = CGSizeMake(56, 56);
    content.imageProperties.cornerRadius = 8;
    cell.contentConfiguration = content;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    __weak UITableViewCell *weakCell = cell;
    dispatch_async(_thumbnailQueue, ^{
        @autoreleasepool {
            CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
            NSDictionary *options = @{(id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                                      (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
                                      (id)kCGImageSourceThumbnailMaxPixelSize: @168};
            CGImageRef thumbnail = source ? CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options) : NULL;
            if (source) CFRelease(source);
            UIImage *image = thumbnail ? [UIImage imageWithCGImage:thumbnail] : nil;
            if (thumbnail) CGImageRelease(thumbnail);
            dispatch_async(dispatch_get_main_queue(), ^{
                UITableViewCell *visibleCell = weakCell;
                NSIndexPath *current = visibleCell ? [tableView indexPathForCell:visibleCell] : nil;
                if (!current || current.row >= self->_urls.count || ![self->_urls[current.row] isEqual:url]) return;
                UIListContentConfiguration *updated = (UIListContentConfiguration *)visibleCell.contentConfiguration;
                if (image) {
                    updated.image = image;
                } else {
                    updated.secondaryText = @"无法预览，请检查照片文件";
                }
                visibleCell.contentConfiguration = updated;
            });
        }
    });
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSURL *url = _urls[indexPath.row];
    tableView.userInteractionEnabled = NO;
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    [spinner startAnimating];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:spinner];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *image = [UIImage imageWithContentsOfFile:url.path];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.navigationController.topViewController != self) return;
            tableView.userInteractionEnabled = YES;
            self.navigationItem.rightBarButtonItem = nil;
            if (!image) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法读取模板"
                    message:[NSString stringWithFormat:@"无法读取“%@”，请检查文件是否为有效照片。", url.lastPathComponent]
                    preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
                return;
            }
            self->_onSelect(image);
            [self.navigationController popViewControllerAnimated:YES];
        });
    });
}
@end

@interface ResultViewController : UIViewController
@property (nonatomic, copy) void (^layoutChanged)(CGFloat width, UITraitCollection *traits);
@end

@implementation ResultViewController
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.view.window && self.layoutChanged) {
        self.layoutChanged(self.view.safeAreaLayoutGuide.layoutFrame.size.width, self.traitCollection);
    }
}
@end

@interface MainViewController : UIViewController <PHPickerViewControllerDelegate
#if TARGET_OS_MACCATALYST
    , UIDocumentPickerDelegate
#endif
>
@property (nonatomic, strong) ResultViewController *resultController;
- (void)updateLayoutForWidth:(CGFloat)width traits:(UITraitCollection *)traits;
@end

@implementation MainViewController {
    UIImage *_source;
    UIImage *_target;
    UIImage *_result;
    NSURL *_targetVideoURL;
    NSURL *_resultVideoURL;
    NSURL *_modelURL;
    BOOL _modelsReady;
    BOOL _selectingSource;
    BOOL _selectingVideo;
    BOOL _busy;
    CAGradientLayer *_backgroundGradient;
    PhotoCard *_sourceCard;
    PhotoCard *_targetCard;
    UIScrollView *_inputScrollView;
    UIStackView *_photoStack;
    UIStackView *_workspace;
    UIStackView *_mediaColumn;
    GlassPanel *_controlsPanel;
    UIStackView *_resultSection;
    NSLayoutConstraint *_inputMaxWidth;
    NSLayoutConstraint *_resultMaxWidth;
    NSLayoutConstraint *_consoleWidth;
    NSLayoutConstraint *_resultPreviewWidth;
    NSLayoutConstraint *_resultHeight;
    NSLayoutConstraint *_videoPreviewHeight;
    BOOL _expandedLayout;
    GlassPanel *_modelPanel;
    UILabel *_emptyResultLabel;
    ImageBackdropView *_resultBackdropView;
    UIImageView *_resultView;
    UILabel *_status;
    UILabel *_modelStatus;
#if TARGET_OS_MACCATALYST
    UILabel *_modelPath;
    UIButton *_copyModelPathButton;
#endif
    UILabel *_templateStatus;
    UIActivityIndicatorView *_activity;
    UIProgressView *_progressView;
    UILabel *_progressLabel;
    BOOL _processingMedia;
    BOOL _inputPageVisible;
    BOOL _cancelRequested;
    BOOL _videoPreviewUpdateScheduled;
    UIImage *_pendingVideoPreviewFrame;
    double _pendingProgressValue;
    NSUInteger _pendingCompletedFrames;
    NSUInteger _pendingTotalFrames;
    BOOL _progressUpdateScheduled;
    GlassPanel *_videoPreviewPanel;
    UIImageView *_videoPreviewView;
    UILabel *_videoPreviewStatusLabel;
    UIButton *_cancelProcessingButton;
    UIButton *_modelButton;
    UIButton *_processButton;
    UIButton *_previewButton;
    UIButton *_shareButton;
    UIButton *_saveButton;
    UISegmentedControl *_computeModeControl;
}

- (UILabel *)label:(NSString *)text style:(UIFontTextStyle)style color:(UIColor *)color {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:style];
    label.textColor = color;
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = 0;
    return label;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"FaceMagic";
    self.navigationController.navigationBar.prefersLargeTitles = YES;
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.view.tintColor = UIColor.systemIndigoColor;
    _backgroundGradient = [CAGradientLayer layer];
    _backgroundGradient.startPoint = CGPointMake(0, 0);
    _backgroundGradient.endPoint = CGPointMake(1, 1);
    [self.view.layer insertSublayer:_backgroundGradient atIndex:0];
    [self updateBackground];

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    _inputScrollView = scroll;
    [self.view addSubview:scroll];
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 20;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    NSLayoutConstraint *preferredWidth = [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40];
    preferredWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-32],
        [stack.centerXAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.centerXAnchor],
        [scroll.contentLayoutGuide.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40],
        preferredWidth
    ]];
    _inputMaxWidth = [stack.widthAnchor constraintLessThanOrEqualToConstant:640];
    _inputMaxWidth.active = YES;

    UILabel *intro = [self label:@"选择源人脸照片和目标照片或视频，创建人脸融合效果。"
        style:UIFontTextStyleSubheadline color:UIColor.secondaryLabelColor];
    [stack addArrangedSubview:intro];

    _workspace = [UIStackView new];
    _workspace.axis = UILayoutConstraintAxisVertical;
    _workspace.spacing = 20;
    [stack addArrangedSubview:_workspace];
    UIStackView *mediaColumn = [UIStackView new];
    mediaColumn.axis = UILayoutConstraintAxisVertical;
    mediaColumn.spacing = 12;
    _mediaColumn = mediaColumn;
    GlassPanel *controlsPanel = [GlassPanel new];
    _controlsPanel = controlsPanel;
    UIStackView *controls = [UIStackView new];
    controls.axis = UILayoutConstraintAxisVertical;
    controls.spacing = 12;
    controls.translatesAutoresizingMaskIntoConstraints = NO;
    [controlsPanel.contentView addSubview:controls];
    [NSLayoutConstraint activateConstraints:@[
        [controls.topAnchor constraintEqualToAnchor:controlsPanel.contentView.topAnchor constant:18],
        [controls.bottomAnchor constraintEqualToAnchor:controlsPanel.contentView.bottomAnchor constant:-18],
        [controls.leadingAnchor constraintEqualToAnchor:controlsPanel.contentView.leadingAnchor constant:18],
        [controls.trailingAnchor constraintEqualToAnchor:controlsPanel.contentView.trailingAnchor constant:-18]
    ]];
    [_workspace addArrangedSubview:mediaColumn];
    [_workspace addArrangedSubview:controlsPanel];
    _consoleWidth = [controlsPanel.widthAnchor constraintEqualToAnchor:_workspace.widthAnchor multiplier:0.30];
    [mediaColumn addArrangedSubview:[self label:@"输入选择" style:UIFontTextStyleHeadline color:UIColor.labelColor]];
    [controls addArrangedSubview:[self label:@"融合控制台" style:UIFontTextStyleHeadline color:UIColor.labelColor]];

    _photoStack = [UIStackView new];
    _photoStack.spacing = 12;
    _photoStack.distribution = UIStackViewDistributionFillEqually;
    _sourceCard = [[PhotoCard alloc] initWithTitle:@"源人脸" detail:@"选择模板或自定义照片" symbol:@"person.crop.square"];
    _targetCard = [[PhotoCard alloc] initWithTitle:@"目标媒体" detail:@"选择照片或视频" symbol:@"photo"];
    [_sourceCard addTarget:self action:@selector(selectSource) forControlEvents:UIControlEventTouchUpInside];
    [_targetCard addTarget:self action:@selector(selectTarget) forControlEvents:UIControlEventTouchUpInside];
    [_photoStack addArrangedSubview:_sourceCard];
    [_photoStack addArrangedSubview:_targetCard];
    [mediaColumn addArrangedSubview:_photoStack];
    _templateStatus = [self label:@"" style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor];
    _templateStatus.hidden = YES;
    [mediaColumn addArrangedSubview:_templateStatus];

    _modelPanel = [GlassPanel new];
    _modelPanel.hidden = YES;
    UIStackView *modelStack = [UIStackView new];
    modelStack.axis = UILayoutConstraintAxisVertical;
    modelStack.spacing = 8;
    modelStack.translatesAutoresizingMaskIntoConstraints = NO;
    [_modelPanel.contentView addSubview:modelStack];
    NSLayoutConstraint *modelBottom = [modelStack.bottomAnchor
        constraintEqualToAnchor:_modelPanel.contentView.bottomAnchor constant:-16];
    modelBottom.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [modelStack.topAnchor constraintEqualToAnchor:_modelPanel.contentView.topAnchor constant:16],
        modelBottom,
        [modelStack.leadingAnchor constraintEqualToAnchor:_modelPanel.contentView.leadingAnchor constant:16],
        [modelStack.trailingAnchor constraintEqualToAnchor:_modelPanel.contentView.trailingAnchor constant:-16]
    ]];
    [controls addArrangedSubview:_modelPanel];
    UILabel *modelHeading = [self label:@"本地模型" style:UIFontTextStyleHeadline color:UIColor.labelColor];
    [modelStack addArrangedSubview:modelHeading];
#if TARGET_OS_MACCATALYST
    _modelPath = [self label:@"" style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor];
    [modelStack addArrangedSubview:_modelPath];
    _copyModelPathButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_copyModelPathButton setTitle:@"复制模型文件夹路径" forState:UIControlStateNormal];
    [_copyModelPathButton addTarget:self action:@selector(copyModelPath) forControlEvents:UIControlEventTouchUpInside];
    [modelStack addArrangedSubview:_copyModelPathButton];
#else
    NSString *deviceName = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? @"iPad" : @"iPhone";
    NSString *modelPath = [NSString stringWithFormat:@"请将模型放入“文件”App：我的 %@ › FaceMagic › Models", deviceName];
    [modelStack addArrangedSubview:[self label:modelPath style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor]];
#endif
    _modelStatus = [self label:@"" style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor];
    [modelStack addArrangedSubview:_modelStatus];
    _modelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *modelConfiguration = [UIButtonConfiguration grayButtonConfiguration];
    modelConfiguration.title = @"重新检查模型";
    modelConfiguration.image = [UIImage systemImageNamed:@"arrow.clockwise"];
    modelConfiguration.imagePadding = 12;
    modelConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(14, 16, 14, 16);
    modelConfiguration.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    _modelButton.configuration = modelConfiguration;
    _modelButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    _modelButton.accessibilityHint = @"检查本地模型文件夹中的模型是否齐全。";
    [_modelButton addTarget:self action:@selector(refreshModels) forControlEvents:UIControlEventTouchUpInside];
    [modelStack addArrangedSubview:_modelButton];

    [controls addArrangedSubview:[self label:@"推理设备" style:UIFontTextStyleHeadline color:UIColor.labelColor]];
    _computeModeControl = [[UISegmentedControl alloc] initWithItems:@[@"CPU", @"ALL", @"CPU + GPU"]];
    NSInteger savedMode = [NSUserDefaults.standardUserDefaults integerForKey:FaceComputeModeDefaultsKey];
    if (savedMode < FaceComputeModeCPU || savedMode > FaceComputeModeCPUAndGPU) {
        NSLog(@"无效的推理设备设置：%ld，使用 CPU。", (long)savedMode);
        savedMode = FaceComputeModeCPU;
    }
    _computeModeControl.selectedSegmentIndex = savedMode;
    _computeModeControl.accessibilityLabel = @"推理设备";
    [_computeModeControl addTarget:self action:@selector(computeModeChanged)
                 forControlEvents:UIControlEventValueChanged];
    [controls addArrangedSubview:_computeModeControl];
    [controls addArrangedSubview:[self label:@"ALL 由系统选择 CPU、GPU 或神经网络引擎；CPU + GPU 不使用神经网络引擎。部分模型可能回退到 CPU。"
        style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor]];

    _processButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *processConfiguration = [UIButtonConfiguration filledButtonConfiguration];
    processConfiguration.title = @"开始融合";
    processConfiguration.image = [UIImage systemImageNamed:@"sparkles"];
    processConfiguration.imagePadding = 8;
    processConfiguration.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    processConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(14, 16, 14, 16);
    _processButton.configuration = processConfiguration;
    [_processButton addTarget:self action:@selector(process) forControlEvents:UIControlEventTouchUpInside];
    [controls addArrangedSubview:_processButton];

    UIStackView *statusRow = [UIStackView new];
    statusRow.axis = UILayoutConstraintAxisHorizontal;
    statusRow.alignment = UIStackViewAlignmentCenter;
    statusRow.spacing = 8;
    _activity = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _activity.hidesWhenStopped = YES;
    _status = [self label:@"选择源人脸照片和目标媒体后即可开始，所有处理均在本机进行。"
        style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor];
    [statusRow addArrangedSubview:_activity];
    [statusRow addArrangedSubview:_status];
    [controls addArrangedSubview:statusRow];
    _progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progressView.hidden = YES;
    [controls addArrangedSubview:_progressView];
    _progressLabel = [self label:@"" style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor];
    _progressLabel.hidden = YES;
    [controls addArrangedSubview:_progressLabel];
    _videoPreviewPanel = [GlassPanel new];
    UIStackView *videoPreviewStack = [UIStackView new];
    videoPreviewStack.axis = UILayoutConstraintAxisVertical;
    videoPreviewStack.spacing = 10;
    videoPreviewStack.translatesAutoresizingMaskIntoConstraints = NO;
    [_videoPreviewPanel.contentView addSubview:videoPreviewStack];
    NSLayoutConstraint *videoPreviewBottom = [videoPreviewStack.bottomAnchor
        constraintEqualToAnchor:_videoPreviewPanel.contentView.bottomAnchor constant:-14];
    videoPreviewBottom.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [videoPreviewStack.topAnchor constraintEqualToAnchor:_videoPreviewPanel.contentView.topAnchor constant:14],
        videoPreviewBottom,
        [videoPreviewStack.leadingAnchor constraintEqualToAnchor:_videoPreviewPanel.contentView.leadingAnchor constant:14],
        [videoPreviewStack.trailingAnchor constraintEqualToAnchor:_videoPreviewPanel.contentView.trailingAnchor constant:-14]
    ]];
    [videoPreviewStack addArrangedSubview:[self label:@"预览窗口"
        style:UIFontTextStyleHeadline color:UIColor.labelColor]];
    _videoPreviewView = [UIImageView new];
    _videoPreviewView.backgroundColor = UIColor.blackColor;
    _videoPreviewView.contentMode = UIViewContentModeScaleAspectFit;
    _videoPreviewView.tintColor = UIColor.secondaryLabelColor;
    _videoPreviewView.translatesAutoresizingMaskIntoConstraints = NO;
    _videoPreviewView.clipsToBounds = YES;
    _videoPreviewView.layer.cornerRadius = 12;
    _videoPreviewView.isAccessibilityElement = YES;
    _videoPreviewView.accessibilityLabel = @"融合结果预览";
    _videoPreviewHeight = [_videoPreviewView.heightAnchor constraintEqualToConstant:220];
    _videoPreviewHeight.active = YES;
    [videoPreviewStack addArrangedSubview:_videoPreviewView];
    _videoPreviewStatusLabel = [self label:@"照片融合完成后显示结果；视频融合时显示实时结果帧。"
        style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor];
    [videoPreviewStack addArrangedSubview:_videoPreviewStatusLabel];
    _cancelProcessingButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *cancelConfiguration = [UIButtonConfiguration grayButtonConfiguration];
    cancelConfiguration.title = @"停止处理";
    cancelConfiguration.image = [UIImage systemImageNamed:@"stop.fill"];
    cancelConfiguration.imagePadding = 8;
    cancelConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(12, 14, 12, 14);
    cancelConfiguration.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    _cancelProcessingButton.configuration = cancelConfiguration;
    _cancelProcessingButton.tintColor = UIColor.systemRedColor;
    _cancelProcessingButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [_cancelProcessingButton addTarget:self action:@selector(cancelVideoProcessing)
                      forControlEvents:UIControlEventTouchUpInside];
    _cancelProcessingButton.hidden = YES;
    [videoPreviewStack addArrangedSubview:_cancelProcessingButton];
    [mediaColumn addArrangedSubview:_videoPreviewPanel];
    UIView *controlsSpacer = [UIView new];
    [controlsSpacer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];
    [controls addArrangedSubview:controlsSpacer];
    [controls setCustomSpacing:8 afterView:_processButton];

    UIScrollView *resultScroll = [UIScrollView new];
    resultScroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.resultController.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.resultController.view.tintColor = UIColor.systemIndigoColor;
    [self.resultController.view addSubview:resultScroll];
    UIStackView *resultStack = [UIStackView new];
    resultStack.axis = UILayoutConstraintAxisVertical;
    resultStack.spacing = 20;
    resultStack.translatesAutoresizingMaskIntoConstraints = NO;
    [resultScroll addSubview:resultStack];
    NSLayoutConstraint *resultWidth = [resultStack.widthAnchor constraintEqualToAnchor:resultScroll.frameLayoutGuide.widthAnchor constant:-40];
    resultWidth.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [resultScroll.topAnchor constraintEqualToAnchor:self.resultController.view.safeAreaLayoutGuide.topAnchor],
        [resultScroll.bottomAnchor constraintEqualToAnchor:self.resultController.view.safeAreaLayoutGuide.bottomAnchor],
        [resultScroll.leadingAnchor constraintEqualToAnchor:self.resultController.view.safeAreaLayoutGuide.leadingAnchor],
        [resultScroll.trailingAnchor constraintEqualToAnchor:self.resultController.view.safeAreaLayoutGuide.trailingAnchor],
        [resultStack.topAnchor constraintEqualToAnchor:resultScroll.contentLayoutGuide.topAnchor constant:12],
        [resultStack.bottomAnchor constraintEqualToAnchor:resultScroll.contentLayoutGuide.bottomAnchor constant:-32],
        [resultStack.centerXAnchor constraintEqualToAnchor:resultScroll.frameLayoutGuide.centerXAnchor],
        [resultScroll.contentLayoutGuide.widthAnchor constraintEqualToAnchor:resultScroll.frameLayoutGuide.widthAnchor],
        [resultStack.widthAnchor constraintLessThanOrEqualToAnchor:resultScroll.frameLayoutGuide.widthAnchor constant:-40],
        resultWidth
    ]];
    _resultMaxWidth = [resultStack.widthAnchor constraintLessThanOrEqualToConstant:640];
    _resultMaxWidth.active = YES;
    _emptyResultLabel = [self label:@"暂无融合结果，请在输入页面选择源人脸照片和目标媒体后开始处理。"
        style:UIFontTextStyleBody color:UIColor.secondaryLabelColor];
    [resultStack addArrangedSubview:_emptyResultLabel];
    _resultSection = [UIStackView new];
    _resultSection.axis = UILayoutConstraintAxisVertical;
    _resultSection.spacing = 20;
    UIStackView *resultPreview = [UIStackView new];
    resultPreview.axis = UILayoutConstraintAxisVertical;
    resultPreview.spacing = 12;
    [resultPreview addArrangedSubview:[self label:@"融合结果" style:UIFontTextStyleHeadline color:UIColor.labelColor]];
    [_resultSection addArrangedSubview:resultPreview];
    _resultPreviewWidth = [resultPreview.widthAnchor constraintEqualToAnchor:_resultSection.widthAnchor multiplier:0.65];
    UIStackView *resultActions = [UIStackView new];
    resultActions.axis = UILayoutConstraintAxisVertical;
    resultActions.spacing = 12;
    [_resultSection addArrangedSubview:resultActions];
    GlassPanel *resultPanel = [GlassPanel new];
    _resultBackdropView = [ImageBackdropView new];
    _resultBackdropView.translatesAutoresizingMaskIntoConstraints = NO;
    _resultBackdropView.hidden = YES;
    [resultPanel.contentView addSubview:_resultBackdropView];
    [NSLayoutConstraint activateConstraints:@[
        [_resultBackdropView.topAnchor constraintEqualToAnchor:resultPanel.contentView.topAnchor],
        [_resultBackdropView.bottomAnchor constraintEqualToAnchor:resultPanel.contentView.bottomAnchor],
        [_resultBackdropView.leadingAnchor constraintEqualToAnchor:resultPanel.contentView.leadingAnchor],
        [_resultBackdropView.trailingAnchor constraintEqualToAnchor:resultPanel.contentView.trailingAnchor]
    ]];
    _resultView = [UIImageView new];
    _resultView.contentMode = UIViewContentModeScaleAspectFit;
    _resultView.backgroundColor = UIColor.clearColor;
    _resultView.translatesAutoresizingMaskIntoConstraints = NO;
    [_resultView setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisVertical];
    [_resultView setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _resultView.isAccessibilityElement = YES;
    _resultView.accessibilityLabel = @"融合结果预览";
    [resultPanel.contentView addSubview:_resultView];
    [NSLayoutConstraint activateConstraints:@[
        [_resultView.topAnchor constraintEqualToAnchor:resultPanel.contentView.topAnchor constant:8],
        [_resultView.bottomAnchor constraintEqualToAnchor:resultPanel.contentView.bottomAnchor constant:-8],
        [_resultView.leadingAnchor constraintEqualToAnchor:resultPanel.contentView.leadingAnchor constant:8],
        [_resultView.trailingAnchor constraintEqualToAnchor:resultPanel.contentView.trailingAnchor constant:-8]
    ]];
    _resultHeight = [resultPanel.heightAnchor constraintEqualToConstant:260];
    _resultHeight.priority = UILayoutPriorityDefaultHigh;
    _resultHeight.active = YES;
    [resultPreview addArrangedSubview:resultPanel];
    _previewButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *previewConfiguration = [UIButtonConfiguration grayButtonConfiguration];
    previewConfiguration.title = @"全屏预览";
    previewConfiguration.image = [UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right"];
    previewConfiguration.imagePadding = 8;
    previewConfiguration.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    previewConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(12, 16, 12, 16);
    _previewButton.configuration = previewConfiguration;
    [_previewButton addTarget:self action:@selector(previewResult) forControlEvents:UIControlEventTouchUpInside];
    [resultActions addArrangedSubview:_previewButton];
    _shareButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *shareConfiguration = [UIButtonConfiguration tintedButtonConfiguration];
    shareConfiguration.title = @"分享结果";
    shareConfiguration.image = [UIImage systemImageNamed:@"square.and.arrow.up"];
    shareConfiguration.imagePadding = 8;
    shareConfiguration.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    shareConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(12, 16, 12, 16);
    _shareButton.configuration = shareConfiguration;
    [_shareButton addTarget:self action:@selector(share) forControlEvents:UIControlEventTouchUpInside];
    [resultActions addArrangedSubview:_shareButton];
    _saveButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *saveConfiguration = [UIButtonConfiguration tintedButtonConfiguration];
    saveConfiguration.title = @"保存到相册";
    saveConfiguration.image = [UIImage systemImageNamed:@"square.and.arrow.down"];
    saveConfiguration.imagePadding = 8;
    saveConfiguration.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    saveConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(12, 16, 12, 16);
    _saveButton.configuration = saveConfiguration;
    [_saveButton addTarget:self action:@selector(saveToPhotos) forControlEvents:UIControlEventTouchUpInside];
    [resultActions addArrangedSubview:_saveButton];
    [resultStack addArrangedSubview:_resultSection];

    __weak MainViewController *weakSelf = self;
    self.resultController.layoutChanged = ^(CGFloat width, UITraitCollection *traits) {
        [weakSelf updateLayoutForWidth:width traits:traits];
    };
    [self updatePhotoLayout];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationDidBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification object:nil];
    [self refreshModels];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    _inputPageVisible = YES;
    [self updateTargetVideoPreview];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    _inputPageVisible = NO;
    [self updateTargetVideoPreview];
}

- (void)updateTargetVideoPreview {
    [_targetCard setVideoPreviewActive:_inputPageVisible && !_processingMedia &&
        self.tabBarController.selectedViewController == self.navigationController &&
        UIApplication.sharedApplication.applicationState == UIApplicationStateActive];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (!self.isViewLoaded) return;
    [self updatePhotoLayout];
    [self updateBackground];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updatePhotoLayout];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _backgroundGradient.frame = self.view.bounds;
    [CATransaction commit];
}

- (void)updateBackground {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    UIColor *start = dark ? [UIColor colorWithRed:0.07 green:0.09 blue:0.19 alpha:1]
                          : [UIColor colorWithRed:0.90 green:0.93 blue:0.99 alpha:1];
    UIColor *middle = dark ? [UIColor colorWithRed:0.08 green:0.16 blue:0.23 alpha:1]
                           : [UIColor colorWithRed:0.93 green:0.96 blue:0.99 alpha:1];
    UIColor *end = dark ? [UIColor colorWithRed:0.08 green:0.19 blue:0.21 alpha:1]
                        : [UIColor colorWithRed:0.87 green:0.95 blue:0.95 alpha:1];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _backgroundGradient.colors = @[(__bridge id)start.CGColor, (__bridge id)middle.CGColor, (__bridge id)end.CGColor];
    [CATransaction commit];
}

- (void)updatePhotoLayout {
    [self updateLayoutForWidth:self.view.safeAreaLayoutGuide.layoutFrame.size.width traits:self.traitCollection];
}

- (void)updateLayoutForWidth:(CGFloat)width traits:(UITraitCollection *)traits {
    BOOL accessibility = UIContentSizeCategoryIsAccessibilityCategory(traits.preferredContentSizeCategory);
    BOOL expanded = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad &&
        width >= 850 && !accessibility;
    UILayoutConstraintAxis photoAxis = accessibility
        ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
    if (_photoStack.axis != photoAxis) _photoStack.axis = photoAxis;
    if (_expandedLayout == expanded) return;
    _expandedLayout = expanded;
    _consoleWidth.active = expanded;
    _resultPreviewWidth.active = expanded;
    _workspace.axis = expanded ? UILayoutConstraintAxisHorizontal : UILayoutConstraintAxisVertical;
    _workspace.alignment = UIStackViewAlignmentFill;
    [_workspace removeArrangedSubview:_mediaColumn];
    [_workspace removeArrangedSubview:_controlsPanel];
    if (expanded) {
        [_workspace insertArrangedSubview:_controlsPanel atIndex:0];
        [_workspace insertArrangedSubview:_mediaColumn atIndex:1];
    } else {
        [_workspace insertArrangedSubview:_mediaColumn atIndex:0];
        [_workspace insertArrangedSubview:_controlsPanel atIndex:1];
    }
    _resultSection.axis = expanded ? UILayoutConstraintAxisHorizontal : UILayoutConstraintAxisVertical;
    _resultSection.alignment = expanded ? UIStackViewAlignmentTop : UIStackViewAlignmentFill;
    _inputMaxWidth.constant = expanded ? 1280 : 640;
    _resultMaxWidth.constant = expanded ? 1280 : 640;
    _resultHeight.constant = expanded ? 420 : 260;
    _videoPreviewHeight.constant = expanded ? 300 : 220;
    [_sourceCard setExpandedLayout:expanded];
    [_targetCard setExpandedLayout:expanded];
    self.navigationItem.largeTitleDisplayMode = expanded ? UINavigationItemLargeTitleDisplayModeNever : UINavigationItemLargeTitleDisplayModeAutomatic;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)updateControls {
    [self updateTargetVideoPreview];
    _sourceCard.enabled = !_busy;
    _targetCard.enabled = !_busy;
    _modelButton.enabled = !_busy;
    _computeModeControl.enabled = !_busy;
    BOOL hasResult = _result || _resultVideoURL;
    _processButton.enabled = !_busy && _source && (_target || _targetVideoURL) && _modelsReady;
    _cancelProcessingButton.hidden = !_processingMedia || !_targetVideoURL;
    _cancelProcessingButton.enabled = _processingMedia && _targetVideoURL && !_cancelRequested;
    _previewButton.enabled = !_busy && hasResult;
    _shareButton.enabled = !_busy && hasResult;
    _saveButton.enabled = !_busy && hasResult;
    _resultSection.hidden = !hasResult;
    _emptyResultLabel.hidden = hasResult;
    _emptyResultLabel.text = _busy ? @"正在处理，请稍候。" :
        @"暂无融合结果，请在输入页面选择源人脸照片和目标媒体后开始处理。";
    if (_busy) {
        [_activity startAnimating];
    } else {
        [_activity stopAnimating];
    }
}

- (BOOL)isVideoCancellationRequested {
    @synchronized (self) {
        return _cancelRequested;
    }
}

- (void)cancelVideoProcessing {
    if (!_processingMedia || !_targetVideoURL || _cancelRequested) return;
    @synchronized (self) {
        _cancelRequested = YES;
    }
    _cancelProcessingButton.enabled = NO;
    _videoPreviewStatusLabel.text = @"正在停止；当前画面完成后将结束处理。";
    _status.text = @"正在停止视频处理…";
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, _status.text);
}

- (void)enqueueVideoPreviewFrame:(UIImage *)frame {
    @synchronized (self) {
        _pendingVideoPreviewFrame = frame;
        if (_videoPreviewUpdateScheduled) return;
        _videoPreviewUpdateScheduled = YES;
    }
    __weak MainViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        MainViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        UIImage *latestFrame = nil;
        @synchronized (strongSelf) {
            latestFrame = strongSelf->_pendingVideoPreviewFrame;
            strongSelf->_pendingVideoPreviewFrame = nil;
            strongSelf->_videoPreviewUpdateScheduled = NO;
        }
        if (strongSelf->_processingMedia) {
            strongSelf->_videoPreviewView.image = latestFrame;
            if (!strongSelf->_cancelRequested) {
                strongSelf->_videoPreviewStatusLabel.text = @"正在显示最新完成融合的画面。停止处理将放弃本次视频结果。";
            }
        }
    });
}

- (void)enqueueProgressUpdate:(double)progress video:(BOOL)video
              completedFrames:(NSUInteger)completedFrames totalFrames:(NSUInteger)totalFrames {
    @synchronized (self) {
        _pendingProgressValue = MAX(_pendingProgressValue, progress);
        if (video && totalFrames > 0) {
            _pendingCompletedFrames = completedFrames;
            _pendingTotalFrames = totalFrames;
        }
        if (_progressUpdateScheduled) return;
        _progressUpdateScheduled = YES;
    }
    __weak MainViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        MainViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        double latestProgress;
        NSUInteger latestCompletedFrames;
        NSUInteger latestTotalFrames;
        @synchronized (strongSelf) {
            latestProgress = strongSelf->_pendingProgressValue;
            latestCompletedFrames = strongSelf->_pendingCompletedFrames;
            latestTotalFrames = strongSelf->_pendingTotalFrames;
            strongSelf->_progressUpdateScheduled = NO;
        }
        if (!strongSelf->_processingMedia) return;
        [strongSelf->_progressView setProgress:latestProgress animated:YES];
        if (video) {
            NSString *frames = latestTotalFrames > 0
                ? [NSString stringWithFormat:@"%lu/%lu", (unsigned long)latestCompletedFrames,
                    (unsigned long)latestTotalFrames]
                : @"0/未知";
            strongSelf->_progressLabel.text = [NSString stringWithFormat:
                @"视频处理进度：%.0f%%（已处理 %@ 帧）", latestProgress * 100, frames];
        } else {
            strongSelf->_progressLabel.text = [NSString stringWithFormat:
                @"融合阶段进度（估算）：%.0f%%", latestProgress * 100];
        }
    });
}

- (void)computeModeChanged {
    [NSUserDefaults.standardUserDefaults setInteger:_computeModeControl.selectedSegmentIndex
                                             forKey:FaceComputeModeDefaultsKey];
}

- (void)selectSource {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"选择源人脸"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"从模板选择" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [self selectTemplate]; }]];
#if TARGET_OS_MACCATALYST
    [menu addAction:[UIAlertAction actionWithTitle:@"从文件选择照片" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [self selectFileSource:YES video:NO]; }]];
#endif
    [menu addAction:[UIAlertAction actionWithTitle:@"从照片图库选择" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [self selectPhoto:YES]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = _sourceCard;
    menu.popoverPresentationController.sourceRect = _sourceCard.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)selectTemplate {
    NSError *error = nil;
    NSURL *documents = [[NSFileManager defaultManager] URLForDirectory:NSDocumentDirectory
        inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:&error];
    NSURL *directory = documents ? [TemplateStore directoryInDocumentsURL:documents error:&error] : nil;
    if (!directory) {
        _templateStatus.text = [NSString stringWithFormat:@"无法读取模板：%@", error.localizedDescription ?: @"未知错误"];
        _templateStatus.hidden = NO;
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, _templateStatus.text);
        return;
    }
    _templateStatus.hidden = YES;
    __weak MainViewController *weakSelf = self;
    TemplateViewController *controller = [[TemplateViewController alloc] initWithDirectory:directory onSelect:^(UIImage *image) {
        MainViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf setSelectedPhoto:image source:YES];
        [strongSelf updateControls];
    }];
    [self.navigationController pushViewController:controller animated:YES];
}

- (void)setSelectedPhoto:(UIImage *)image source:(BOOL)source {
    if (source) {
        _source = image;
        [_sourceCard setPhoto:image];
    } else {
        [_targetCard setPhoto:image];
        if (_targetVideoURL) [[NSFileManager defaultManager] removeItemAtURL:_targetVideoURL error:nil];
        _targetVideoURL = nil;
        _target = image;
    }
    [self clearResult];
    _status.text = @"照片和模型仅在此设备上处理。";
}

- (void)setSelectedVideoURL:(NSURL *)url {
    [_targetCard setVideoURL:url];
    if (_targetVideoURL) [[NSFileManager defaultManager] removeItemAtURL:_targetVideoURL error:nil];
    _targetVideoURL = url;
    _target = nil;
    [self clearResult];
    _status.text = @"视频和模型仅在此设备上处理。";
}

+ (NSURL *)copyInputVideoAtURL:(NSURL *)url error:(NSError **)error {
    NSString *extension = url.pathExtension.length ? url.pathExtension : @"mov";
    NSURL *destination = [NSURL fileURLWithPath:[NSTemporaryDirectory()
        stringByAppendingPathComponent:[NSString stringWithFormat:
            @"FaceMagic-input-%@.%@", NSUUID.UUID.UUIDString, extension]]];
    return [[NSFileManager defaultManager] copyItemAtURL:url toURL:destination error:error] ? destination : nil;
}

- (void)updateInputPreview {
    if (_processingMedia) return;
    if (_result) {
        _videoPreviewView.image = _result;
        _videoPreviewStatusLabel.text = @"最近一次融合结果预览。";
    } else if (_resultVideoURL) {
        _videoPreviewStatusLabel.text = @"视频融合最新画面；完整结果可在“结果”页面预览。";
    } else if (_targetVideoURL) {
        _videoPreviewView.image = nil;
        _videoPreviewStatusLabel.text = @"开始视频融合后，此处显示最新结果帧。";
    } else if (_target) {
        _videoPreviewView.image = nil;
        _videoPreviewStatusLabel.text = @"照片融合完成后，此处显示结果。";
    } else {
        _videoPreviewView.image = nil;
        _videoPreviewStatusLabel.text = @"照片融合完成后显示结果；视频融合时显示实时结果帧。";
    }
}

- (void)clearResult {
    if (_resultVideoURL) [[NSFileManager defaultManager] removeItemAtURL:_resultVideoURL error:nil];
    _resultVideoURL = nil;
    _result = nil;
    _videoPreviewView.image = nil;
    _resultView.image = nil;
    [_resultBackdropView setImage:nil];
    _resultBackdropView.hidden = YES;
    [self updateInputPreview];
}

- (void)selectTarget {
    if (_busy) return;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"选择目标媒体"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
#if TARGET_OS_MACCATALYST
    [menu addAction:[UIAlertAction actionWithTitle:@"从文件选择照片" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [self selectFileSource:NO video:NO]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"从文件选择视频" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [self selectFileSource:NO video:YES]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"从照片图库选择照片" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [self selectPhoto:NO]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"从照片图库选择视频" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [self selectVideo]; }]];
#else
    [menu addAction:[UIAlertAction actionWithTitle:@"选择照片" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [self selectPhoto:NO]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"选择视频" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [self selectVideo]; }]];
#endif
    [menu addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = _targetCard;
    menu.popoverPresentationController.sourceRect = _targetCard.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}

#if TARGET_OS_MACCATALYST
- (void)selectFileSource:(BOOL)source video:(BOOL)video {
    if (_busy) return;
    _selectingSource = source;
    _selectingVideo = video;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[video ? UTTypeMovie : UTTypeImage] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self.tabBarController presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    BOOL source = _selectingSource;
    BOOL video = _selectingVideo;
    _busy = YES;
    _status.text = video ? @"正在读取视频…" : @"正在读取图片…";
    [self updateControls];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSURL *videoURL = nil;
        UIImage *image = nil;
        if (video) {
            videoURL = [MainViewController copyInputVideoAtURL:url error:&error];
        } else {
            NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:&error];
            if (data) image = [UIImage imageWithData:data];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            if (videoURL) {
                [self setSelectedVideoURL:videoURL];
            } else if (image) {
                [self setSelectedPhoto:image source:source];
            } else {
                self->_status.text = error.localizedDescription ?: (video ? @"无法读取所选视频。" : @"无法读取所选图片。");
                UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self->_status.text);
            }
            [self refreshModels];
        });
    });
}
#endif

- (void)selectPhoto:(BOOL)source {
    [self selectMediaSource:source video:NO];
}

- (void)selectVideo {
    [self selectMediaSource:NO video:YES];
}

- (void)selectMediaSource:(BOOL)source video:(BOOL)video {
    if (_busy) return;
    _busy = YES;
    [self updateControls];
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelReadWrite
        handler:^(PHAuthorizationStatus status) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_busy = NO;
                [self updateControls];
                if (status != PHAuthorizationStatusAuthorized && status != PHAuthorizationStatusLimited) {
                    self->_status.text = @"未授予相册访问权限，仍可通过系统照片选择器选择照片。";
                    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self->_status.text);
                }
                self->_selectingSource = source;
                self->_selectingVideo = video;
                PHPickerConfiguration *config = [PHPickerConfiguration new];
                config.filter = video ? [PHPickerFilter videosFilter] : [PHPickerFilter imagesFilter];
                config.selectionLimit = 1;
                PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
                picker.delegate = self;
                [self.tabBarController presentViewController:picker animated:YES completion:nil];
            });
        }];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    PHPickerResult *selection = results.firstObject;
    if (!selection) return;
    BOOL source = _selectingSource;
    BOOL video = _selectingVideo;
    if (video) {
        NSItemProvider *provider = selection.itemProvider;
        NSString *typeIdentifier = UTTypeMovie.identifier;
        if (![provider hasItemConformingToTypeIdentifier:typeIdentifier]) {
            _status.text = @"无法读取所选视频。";
            UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, _status.text);
            return;
        }
        _busy = YES;
        _status.text = @"正在读取视频…";
        [self updateControls];
        [provider loadFileRepresentationForTypeIdentifier:typeIdentifier
            completionHandler:^(NSURL *fileURL, NSError *error) {
                NSURL *copiedURL = nil;
                if (fileURL && !error) {
                    copiedURL = [MainViewController copyInputVideoAtURL:fileURL error:&error];
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    self->_busy = NO;
                    if (error || !copiedURL) {
                        self->_status.text = error.localizedDescription ?: @"无法读取所选视频。";
                        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self->_status.text);
                    } else {
                        [self setSelectedVideoURL:copiedURL];
                    }
                    [self refreshModels];
                });
            }];
        return;
    }
    if (![selection.itemProvider canLoadObjectOfClass:UIImage.class]) {
        _status.text = @"无法读取所选图片。";
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, _status.text);
        return;
    }
    _busy = YES;
    _status.text = @"正在读取图片…";
    [self updateControls];
    [selection.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_busy = NO;
            if (error || ![object isKindOfClass:UIImage.class]) {
                self->_status.text = error.localizedDescription ?: @"无法读取所选图片。";
                UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self->_status.text);
            } else {
                [self setSelectedPhoto:(UIImage *)object source:source];
            }
            [self refreshModels];
        });
    }];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    [self updateTargetVideoPreview];
    [self refreshModels];
}

- (void)applicationWillResignActive:(NSNotification *)notification {
    [_targetCard setVideoPreviewActive:NO];
}

#if TARGET_OS_MACCATALYST
- (void)copyModelPath {
    if (!_modelURL) return;
    UIPasteboard.generalPasteboard.string = _modelURL.path;
    _status.text = @"模型文件夹路径已复制，可在访达中使用“前往文件夹”打开。";
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, _status.text);
}
#endif

- (void)refreshModels {
    if (_busy) return;
    NSError *error = nil;
    NSURL *documents = [[NSFileManager defaultManager] URLForDirectory:NSDocumentDirectory
        inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:&error];
    _modelURL = documents ? [FaceProcessor modelDirectoryInDocumentsURL:documents error:&error] : nil;
    _modelsReady = _modelURL && [FaceProcessor validateModelDirectory:_modelURL error:&error];
    _modelPanel.hidden = _modelsReady;
#if TARGET_OS_MACCATALYST
    _modelPath.text = _modelURL
        ? [NSString stringWithFormat:@"请将模型直接放入以下文件夹：\n%@", _modelURL.path]
        : @"无法获取模型文件夹路径。";
    _copyModelPathButton.enabled = _modelURL != nil;
#endif
    if (!_modelsReady) {
        _modelStatus.text = [NSString stringWithFormat:@"模型未就绪：%@", error.localizedDescription ?: @"无法检查模型文件夹。"];
    }
    error = nil;
    NSURL *templates = documents ? [TemplateStore directoryInDocumentsURL:documents error:&error] : nil;
    _templateStatus.hidden = templates != nil;
    if (!templates) {
        _templateStatus.text = [NSString stringWithFormat:@"无法创建模板文件夹：%@", error.localizedDescription ?: @"无法访问应用文稿目录。"];
    }
    [self updateControls];
}

- (void)process {
    if (_busy) return;
    [self refreshModels];
    if (!_source || (!_target && !_targetVideoURL) || !_modelsReady) return;
    _busy = YES;
    [self clearResult];
    BOOL video = _targetVideoURL != nil;
    @synchronized (self) {
        _cancelRequested = NO;
        _pendingProgressValue = 0;
        _pendingCompletedFrames = 0;
        _pendingTotalFrames = 0;
    }
    _processingMedia = YES;
    [self updateTargetVideoPreview];
    _progressView.progress = 0;
    _progressView.hidden = NO;
    _progressLabel.hidden = NO;
    _videoPreviewView.image = nil;
    _videoPreviewStatusLabel.text = video ? @"正在准备首帧预览；停止处理将放弃本次视频结果。" :
        @"正在融合照片；完成后显示结果。";
    _progressLabel.text = video ? @"视频处理进度：0%（已处理 0/未知 帧）" : @"融合阶段进度（估算）：0%";
    _status.text = video ? @"正在本机逐帧处理视频，请稍候…" : @"正在本机处理，请稍候…";
    [self updateControls];
    if (video) {
        [self.view layoutIfNeeded];
        CGRect cancelRect = [_cancelProcessingButton convertRect:_cancelProcessingButton.bounds toView:_inputScrollView];
        [_inputScrollView scrollRectToVisible:cancelRect animated:YES];
    }
    BOOL idleTimerWasDisabled = UIApplication.sharedApplication.idleTimerDisabled;
    if (video) UIApplication.sharedApplication.idleTimerDisabled = YES;
    UIImage *source = _source;
    UIImage *target = _target;
    NSURL *targetVideoURL = _targetVideoURL;
    NSURL *url = _modelURL;
    FaceComputeMode computeMode = (FaceComputeMode)_computeModeControl.selectedSegmentIndex;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            void (^reportProgress)(double) = ^(double progress) {
                [self enqueueProgressUpdate:progress video:video completedFrames:0 totalFrames:0];
            };
            void (^reportPreview)(UIImage *) = ^(UIImage *frame) {
                [self enqueueVideoPreviewFrame:frame];
            };
            BOOL (^shouldCancel)(void) = ^BOOL {
                return [self isVideoCancellationRequested];
            };
            UIImage *result = nil;
            NSURL *resultVideoURL = nil;
            if (video) {
                resultVideoURL = [FaceProcessor swapSource:source videoURL:targetVideoURL modelURL:url
                    computeMode:computeMode progress:reportProgress
                    frameProgress:^(NSUInteger completedFrames, NSUInteger totalFrames) {
                        [self enqueueProgressUpdate:0 video:YES completedFrames:completedFrames totalFrames:totalFrames];
                    } preview:reportPreview
                    shouldCancel:shouldCancel error:&error];
            } else {
                result = [FaceProcessor swapSource:source target:target modelURL:url
                computeMode:computeMode
                progress:^(double progress) {
                    reportProgress(progress);
                } error:&error];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (video) UIApplication.sharedApplication.idleTimerDisabled = idleTimerWasDisabled;
                BOOL cancelled = video && error.domain.length &&
                    [error.domain isEqualToString:@"FaceMagic"] &&
                    error.code == FaceProcessorErrorCodeCancelled;
                self->_processingMedia = NO;
                self->_progressView.hidden = YES;
                self->_progressLabel.hidden = YES;
                self->_busy = NO;
                self->_result = result;
                self->_resultVideoURL = resultVideoURL;
                [self->_resultBackdropView setImage:result];
                self->_resultBackdropView.hidden = result == nil;
                self->_resultView.image = result ?: (resultVideoURL
                    ? [UIImage systemImageNamed:@"video.fill"] : nil);
                [self updateInputPreview];
                self->_status.text = cancelled ? @"已提前停止处理，未生成完整结果视频。" :
                    ((result || resultVideoURL) ? @"处理完成。" :
                    (error.localizedDescription ?: @"处理失败。"));
                if (result || resultVideoURL) {
                    self.tabBarController.selectedIndex = 1;
                }
                [self refreshModels];
                if (video && !resultVideoURL) {
                    [self.view layoutIfNeeded];
                    CGRect processRect = [self->_processButton convertRect:self->_processButton.bounds
                                                                    toView:self->_inputScrollView];
                    [self->_inputScrollView scrollRectToVisible:processRect animated:YES];
                }
                if (!result && !resultVideoURL) {
                    self->_emptyResultLabel.text = self->_status.text;
                }
                UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self->_status.text);
            });
        }
    });
}

- (void)saveToPhotos {
    if (_busy || (!_result && !_resultVideoURL)) return;
    UIImage *image = _result;
    NSURL *videoURL = _resultVideoURL;
    _busy = YES;
    _status.text = @"正在保存到相册…";
    [self updateControls];
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly
        handler:^(PHAuthorizationStatus status) {
            if (status != PHAuthorizationStatusAuthorized && status != PHAuthorizationStatusLimited) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    self->_busy = NO;
                    self->_status.text = @"无法保存：没有添加照片的权限。";
                    [self updateControls];
                    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self->_status.text);
                    NSString *message = status == PHAuthorizationStatusRestricted
                        ? @"相册访问受到设备限制，请检查设备的访问限制。"
                        : @"请在系统设置中允许 FaceMagic 添加照片后重试。";
                    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法保存到相册"
                        message:message preferredStyle:UIAlertControllerStyleAlert];
                    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                    if (status == PHAuthorizationStatusDenied) {
                        [alert addAction:[UIAlertAction actionWithTitle:@"打开设置" style:UIAlertActionStyleDefault
                            handler:^(UIAlertAction *action) {
                                NSURL *url = [NSURL URLWithString:UIApplicationOpenSettingsURLString];
                                [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL success) {
                                    if (!success) {
                                        self->_status.text = @"无法打开设置，请手动打开系统设置。";
                                        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self->_status.text);
                                    }
                                }];
                            }]];
                    }
                    [self.tabBarController presentViewController:alert animated:YES completion:nil];
                });
                return;
            }
            [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                if (videoURL) {
                    [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:videoURL];
                } else {
                    [PHAssetChangeRequest creationRequestForAssetFromImage:image];
                }
            } completionHandler:^(BOOL success, NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    self->_busy = NO;
                    self->_status.text = success ? @"已保存到相册。" :
                        [NSString stringWithFormat:@"保存到相册失败：%@", error.localizedDescription ?: @"未知错误"];
                    [self updateControls];
                    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self->_status.text);
                    UIAlertController *alert = [UIAlertController alertControllerWithTitle:success ? @"保存成功" : @"保存失败"
                        message:self->_status.text preferredStyle:UIAlertControllerStyleAlert];
                    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
                    [self.tabBarController presentViewController:alert animated:YES completion:nil];
                });
            }];
        }];
}

- (void)previewResult {
    if (_resultVideoURL) {
        AVPlayerViewController *player = [AVPlayerViewController new];
        player.player = [AVPlayer playerWithURL:_resultVideoURL];
        [self.resultController presentViewController:player animated:YES completion:^{
            [player.player play];
        }];
        return;
    }
    if (!_result) return;
    UIViewController *preview = [UIViewController new];
    preview.modalPresentationStyle = UIModalPresentationFullScreen;
    preview.view.backgroundColor = UIColor.blackColor;
    ImageBackdropView *backdropView = [ImageBackdropView new];
    [backdropView setImage:_result];
    backdropView.translatesAutoresizingMaskIntoConstraints = NO;
    [preview.view addSubview:backdropView];
    UIImageView *imageView = [[UIImageView alloc] initWithImage:_result];
    imageView.contentMode = UIViewContentModeScaleAspectFit;
    imageView.translatesAutoresizingMaskIntoConstraints = NO;
    imageView.isAccessibilityElement = YES;
    imageView.accessibilityLabel = @"融合结果全屏预览";
    [preview.view addSubview:imageView];
    __weak UIViewController *weakPreview = preview;
    UIButton *closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *configuration = [UIButtonConfiguration tintedButtonConfiguration];
    configuration.title = @"关闭";
    closeButton.configuration = configuration;
    closeButton.translatesAutoresizingMaskIntoConstraints = NO;
    [closeButton addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
        [weakPreview dismissViewControllerAnimated:YES completion:nil];
    }] forControlEvents:UIControlEventTouchUpInside];
    [preview.view addSubview:closeButton];
    [NSLayoutConstraint activateConstraints:@[
        [backdropView.topAnchor constraintEqualToAnchor:preview.view.topAnchor],
        [backdropView.bottomAnchor constraintEqualToAnchor:preview.view.bottomAnchor],
        [backdropView.leadingAnchor constraintEqualToAnchor:preview.view.leadingAnchor],
        [backdropView.trailingAnchor constraintEqualToAnchor:preview.view.trailingAnchor],
        [imageView.topAnchor constraintEqualToAnchor:preview.view.safeAreaLayoutGuide.topAnchor],
        [imageView.bottomAnchor constraintEqualToAnchor:preview.view.safeAreaLayoutGuide.bottomAnchor],
        [imageView.leadingAnchor constraintEqualToAnchor:preview.view.leadingAnchor],
        [imageView.trailingAnchor constraintEqualToAnchor:preview.view.trailingAnchor],
        [closeButton.topAnchor constraintEqualToAnchor:preview.view.safeAreaLayoutGuide.topAnchor constant:8],
        [closeButton.trailingAnchor constraintEqualToAnchor:preview.view.safeAreaLayoutGuide.trailingAnchor constant:-16]
    ]];
    [self.resultController presentViewController:preview animated:YES completion:nil];
}

- (void)share {
    id result = _resultVideoURL ?: _result;
    if (!result) return;
    UIActivityViewController *controller =
        [[UIActivityViewController alloc] initWithActivityItems:@[result] applicationActivities:nil];
    controller.popoverPresentationController.sourceView = _shareButton;
    controller.popoverPresentationController.sourceRect = _shareButton.bounds;
    [self.resultController presentViewController:controller animated:YES completion:nil];
}
@end

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    NSError *cleanupError = nil;
    if (![FaceProcessor removeAbandonedVideoFramesInDirectory:
            [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] error:&cleanupError]) {
        NSLog(@"无法清理上次运行遗留的视频帧：%@", cleanupError);
    }
    return YES;
}

- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
    options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *configuration =
        [[UISceneConfiguration alloc] initWithName:@"Default Configuration"
                                       sessionRole:connectingSceneSession.role];
    configuration.delegateClass = SceneDelegate.class;
    return configuration;
}
@end

@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    MainViewController *input = [MainViewController new];
    input.resultController = [ResultViewController new];
    input.resultController.title = @"融合结果";
    UINavigationController *inputNavigation = [[UINavigationController alloc] initWithRootViewController:input];
    UINavigationController *resultNavigation = [[UINavigationController alloc] initWithRootViewController:input.resultController];
    inputNavigation.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"输入"
        image:[UIImage systemImageNamed:@"photo.on.rectangle"] tag:0];
    resultNavigation.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"结果"
        image:[UIImage systemImageNamed:@"sparkles"] tag:1];
    UITabBarController *tabs = [UITabBarController new];
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
    if (@available(iOS 26.0, *)) {
        tabs.tabBarMinimizeBehavior = UITabBarMinimizeBehaviorOnScrollDown;
    }
#endif
    tabs.viewControllers = @[inputNavigation, resultNavigation];
    self.window.rootViewController = tabs;
    [self.window makeKeyAndVisible];
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
