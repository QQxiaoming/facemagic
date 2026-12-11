#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#import <ImageIO/ImageIO.h>
#import "FaceProcessor.h"
#import "TemplateStore.h"

@interface PhotoCard : UIControl
- (instancetype)initWithTitle:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol;
- (void)setPhoto:(UIImage *)photo;
@end

@implementation PhotoCard {
    NSString *_photoTitle;
    UIImageView *_photoView;
    UIView *_placeholder;
}

- (instancetype)initWithTitle:(NSString *)title detail:(NSString *)detail symbol:(NSString *)symbol {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    _photoTitle = [title copy];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityHint = @"轻点选择或更换照片。";

    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.userInteractionEnabled = NO;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor]
    ]];

    UIView *preview = [UIView new];
    preview.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    preview.layer.cornerRadius = 16;
    preview.clipsToBounds = YES;
    [preview.heightAnchor constraintEqualToConstant:180].active = YES;
    [stack addArrangedSubview:preview];

    _photoView = [UIImageView new];
    _photoView.contentMode = UIViewContentModeScaleAspectFit;
    _photoView.translatesAutoresizingMaskIntoConstraints = NO;
    [preview addSubview:_photoView];
    [NSLayoutConstraint activateConstraints:@[
        [_photoView.topAnchor constraintEqualToAnchor:preview.topAnchor],
        [_photoView.bottomAnchor constraintEqualToAnchor:preview.bottomAnchor],
        [_photoView.leadingAnchor constraintEqualToAnchor:preview.leadingAnchor],
        [_photoView.trailingAnchor constraintEqualToAnchor:preview.trailingAnchor]
    ]];

    UIStackView *placeholder = [UIStackView new];
    placeholder.axis = UILayoutConstraintAxisVertical;
    placeholder.alignment = UIStackViewAlignmentCenter;
    placeholder.spacing = 8;
    placeholder.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    icon.tintColor = UIColor.secondaryLabelColor;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithTextStyle:UIFontTextStyleTitle2];
    UILabel *prompt = [UILabel new];
    prompt.text = @"添加照片";
    prompt.textColor = UIColor.secondaryLabelColor;
    prompt.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    prompt.adjustsFontForContentSizeCategory = YES;
    [placeholder addArrangedSubview:icon];
    [placeholder addArrangedSubview:prompt];
    [preview addSubview:placeholder];
    [NSLayoutConstraint activateConstraints:@[
        [placeholder.centerXAnchor constraintEqualToAnchor:preview.centerXAnchor],
        [placeholder.centerYAnchor constraintEqualToAnchor:preview.centerYAnchor],
        [placeholder.leadingAnchor constraintGreaterThanOrEqualToAnchor:preview.leadingAnchor constant:8],
        [placeholder.trailingAnchor constraintLessThanOrEqualToAnchor:preview.trailingAnchor constant:-8]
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
    _photoView.image = photo;
    _placeholder.hidden = photo != nil;
    self.accessibilityLabel = _photoTitle;
    self.accessibilityValue = photo ? @"已选择照片" : @"未选择照片";
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.65 : 1;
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
    return _loadError ?: @"在“文件”App 的 FaceMagic › Templates 文件夹中添加照片后，返回此处查看。";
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

@interface MainViewController : UIViewController <PHPickerViewControllerDelegate>
@end

@implementation MainViewController {
    UIImage *_source;
    UIImage *_target;
    UIImage *_result;
    NSURL *_modelURL;
    BOOL _modelsReady;
    BOOL _selectingSource;
    BOOL _busy;
    UIScrollView *_scroll;
    PhotoCard *_sourceCard;
    PhotoCard *_targetCard;
    UIStackView *_photoStack;
    UIStackView *_resultSection;
    UIImageView *_resultView;
    UILabel *_status;
    UILabel *_modelStatus;
    UILabel *_templateStatus;
    UIActivityIndicatorView *_activity;
    UIButton *_modelButton;
    UIButton *_processButton;
    UIButton *_shareButton;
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

    UIScrollView *scroll = [UIScrollView new];
    _scroll = scroll;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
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
        [stack.widthAnchor constraintLessThanOrEqualToConstant:640],
        preferredWidth
    ]];

    UILabel *intro = [self label:@"选择两张照片，创建人脸融合效果。" style:UIFontTextStyleSubheadline color:UIColor.secondaryLabelColor];
    [stack addArrangedSubview:intro];

    _photoStack = [UIStackView new];
    _photoStack.spacing = 12;
    _photoStack.distribution = UIStackViewDistributionFillEqually;
    _sourceCard = [[PhotoCard alloc] initWithTitle:@"源人脸" detail:@"选择模板或自定义照片" symbol:@"person.crop.square"];
    _targetCard = [[PhotoCard alloc] initWithTitle:@"目标照片" detail:@"选择需要融合的照片" symbol:@"photo"];
    [_sourceCard addTarget:self action:@selector(selectSource) forControlEvents:UIControlEventTouchUpInside];
    [_targetCard addTarget:self action:@selector(selectTarget) forControlEvents:UIControlEventTouchUpInside];
    [_photoStack addArrangedSubview:_sourceCard];
    [_photoStack addArrangedSubview:_targetCard];
    [stack addArrangedSubview:_photoStack];
    _templateStatus = [self label:@"" style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor];
    _templateStatus.hidden = YES;
    [stack addArrangedSubview:_templateStatus];

    UILabel *modelHeading = [self label:@"本地模型" style:UIFontTextStyleHeadline color:UIColor.labelColor];
    [stack addArrangedSubview:modelHeading];
    [stack setCustomSpacing:8 afterView:modelHeading];
    NSString *deviceName = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? @"iPad" : @"iPhone";
    NSString *modelPath = [NSString stringWithFormat:@"请将模型放入“文件”App：我的 %@ › FaceMagic › Models", deviceName];
    [stack addArrangedSubview:[self label:modelPath style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor]];
    [stack setCustomSpacing:8 afterView:stack.arrangedSubviews.lastObject];
    _modelStatus = [self label:@"" style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor];
    [stack addArrangedSubview:_modelStatus];
    [stack setCustomSpacing:8 afterView:_modelStatus];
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
    [stack addArrangedSubview:_modelButton];

    _processButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *processConfiguration = [UIButtonConfiguration filledButtonConfiguration];
    processConfiguration.title = @"开始融合";
    processConfiguration.image = [UIImage systemImageNamed:@"sparkles"];
    processConfiguration.imagePadding = 8;
    processConfiguration.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    processConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(14, 16, 14, 16);
    _processButton.configuration = processConfiguration;
    [_processButton addTarget:self action:@selector(process) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:_processButton];

    UIStackView *statusRow = [UIStackView new];
    statusRow.axis = UILayoutConstraintAxisHorizontal;
    statusRow.alignment = UIStackViewAlignmentCenter;
    statusRow.spacing = 8;
    _activity = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _activity.hidesWhenStopped = YES;
    _status = [self label:@"选择两张照片后即可开始，所有处理均在本机进行。" style:UIFontTextStyleFootnote color:UIColor.secondaryLabelColor];
    [statusRow addArrangedSubview:_activity];
    [statusRow addArrangedSubview:_status];
    [stack addArrangedSubview:statusRow];
    [stack setCustomSpacing:8 afterView:_processButton];

    _resultSection = [UIStackView new];
    _resultSection.axis = UILayoutConstraintAxisVertical;
    _resultSection.spacing = 12;
    [_resultSection addArrangedSubview:[self label:@"融合结果" style:UIFontTextStyleHeadline color:UIColor.labelColor]];
    _resultView = [UIImageView new];
    _resultView.contentMode = UIViewContentModeScaleAspectFit;
    _resultView.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    _resultView.layer.cornerRadius = 16;
    _resultView.clipsToBounds = YES;
    _resultView.isAccessibilityElement = YES;
    _resultView.accessibilityLabel = @"融合结果预览";
    NSLayoutConstraint *resultHeight = [_resultView.heightAnchor constraintEqualToConstant:260];
    resultHeight.priority = UILayoutPriorityDefaultHigh;
    resultHeight.active = YES;
    [_resultSection addArrangedSubview:_resultView];
    _shareButton = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *shareConfiguration = [UIButtonConfiguration tintedButtonConfiguration];
    shareConfiguration.title = @"分享或保存结果";
    shareConfiguration.image = [UIImage systemImageNamed:@"square.and.arrow.up"];
    shareConfiguration.imagePadding = 8;
    shareConfiguration.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    shareConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(12, 16, 12, 16);
    _shareButton.configuration = shareConfiguration;
    [_shareButton addTarget:self action:@selector(share) forControlEvents:UIControlEventTouchUpInside];
    [_resultSection addArrangedSubview:_shareButton];
    [stack addArrangedSubview:_resultSection];

    [self updatePhotoLayout];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationDidBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification object:nil];
    [self refreshModels];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self updatePhotoLayout];
}

- (void)updatePhotoLayout {
    _photoStack.axis = UIContentSizeCategoryIsAccessibilityCategory(self.traitCollection.preferredContentSizeCategory)
        ? UILayoutConstraintAxisVertical : UILayoutConstraintAxisHorizontal;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)updateControls {
    _sourceCard.enabled = !_busy;
    _targetCard.enabled = !_busy;
    _modelButton.enabled = !_busy;
    _processButton.enabled = !_busy && _source && _target && _modelsReady;
    _shareButton.enabled = !_busy && _result;
    _resultSection.hidden = _result == nil;
    if (_busy) {
        [_activity startAnimating];
    } else {
        [_activity stopAnimating];
    }
}

- (void)selectSource {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"选择源人脸"
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"从模板选择" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) { [self selectTemplate]; }]];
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
        _target = image;
        [_targetCard setPhoto:image];
    }
    _result = nil;
    _resultView.image = nil;
    _status.text = @"照片和模型仅在此设备上处理。";
}
- (void)selectTarget { [self selectPhoto:NO]; }

- (void)selectPhoto:(BOOL)source {
    _selectingSource = source;
    PHPickerConfiguration *config = [PHPickerConfiguration new];
    config.filter = [PHPickerFilter imagesFilter];
    config.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    PHPickerResult *selection = results.firstObject;
    if (!selection) return;
    BOOL source = _selectingSource;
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
    [self refreshModels];
}

- (void)refreshModels {
    if (_busy) return;
    NSError *error = nil;
    NSURL *documents = [[NSFileManager defaultManager] URLForDirectory:NSDocumentDirectory
        inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:&error];
    _modelURL = documents ? [FaceProcessor modelDirectoryInDocumentsURL:documents error:&error] : nil;
    _modelsReady = _modelURL && [FaceProcessor validateModelDirectory:_modelURL error:&error];
    _modelStatus.text = _modelsReady ? @"模型文件已就绪。" :
        [NSString stringWithFormat:@"模型未就绪：%@", error.localizedDescription ?: @"无法检查模型文件夹。"];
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
    if (!_source || !_target || !_modelsReady) return;
    _busy = YES;
    _result = nil;
    _resultView.image = nil;
    _status.text = @"正在本机处理，请稍候…";
    [self updateControls];
    UIImage *source = _source;
    UIImage *target = _target;
    NSURL *url = _modelURL;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            UIImage *result = [FaceProcessor swapSource:source target:target modelURL:url error:&error];
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_busy = NO;
                self->_result = result;
                self->_resultView.image = result;
                self->_status.text = result ? @"处理完成。" : (error.localizedDescription ?: @"处理失败。");
                [self refreshModels];
                if (result) {
                    [self.view layoutIfNeeded];
                    CGRect resultRect = [self->_resultSection convertRect:self->_resultSection.bounds toView:self->_scroll];
                    [self->_scroll scrollRectToVisible:resultRect animated:YES];
                }
                UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, self->_status.text);
            });
        }
    });
}

- (void)share {
    if (!_result) return;
    UIActivityViewController *controller =
        [[UIActivityViewController alloc] initWithActivityItems:@[_result] applicationActivities:nil];
    controller.popoverPresentationController.sourceView = _shareButton;
    controller.popoverPresentationController.sourceRect = _shareButton.bounds;
    [self presentViewController:controller animated:YES completion:nil];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [[UINavigationController alloc]
        initWithRootViewController:[MainViewController new]];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
