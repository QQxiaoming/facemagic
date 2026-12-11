#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "FaceProcessor.h"

@interface MainViewController : UIViewController <PHPickerViewControllerDelegate, UIDocumentPickerDelegate>
@end

@implementation MainViewController {
    UIImage *_source;
    UIImage *_target;
    UIImage *_result;
    NSURL *_modelURL;
    BOOL _modelAccess;
    BOOL _selectingSource;
    BOOL _busy;
    UIImageView *_sourceView;
    UIImageView *_targetView;
    UIImageView *_resultView;
    UILabel *_status;
    UIButton *_sourceButton;
    UIButton *_targetButton;
    UIButton *_modelButton;
    UIButton *_processButton;
    UIButton *_shareButton;
}

- (UIButton *)button:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIImageView *)imageView {
    UIImageView *view = [UIImageView new];
    view.contentMode = UIViewContentModeScaleAspectFit;
    view.backgroundColor = UIColor.secondarySystemBackgroundColor;
    view.clipsToBounds = YES;
    view.layer.cornerRadius = 8;
    [view.heightAnchor constraintEqualToConstant:180].active = YES;
    return view;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"FaceMagic";
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-20],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-20],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40]
    ]];
    _sourceButton = [self button:@"选择源人脸照片" action:@selector(selectSource)];
    _targetButton = [self button:@"选择目标照片" action:@selector(selectTarget)];
    _modelButton = [self button:@"选择模型文件夹" action:@selector(selectModels)];
    _processButton = [self button:@"开始融合" action:@selector(process)];
    _shareButton = [self button:@"分享或保存结果" action:@selector(share)];
    _sourceView = [self imageView];
    _targetView = [self imageView];
    _resultView = [self imageView];
    _status = [UILabel new];
    _status.numberOfLines = 0;
    _status.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _status.text = @"请选择源照片、目标照片和包含所需 ONNX 模型的文件夹。图片仅在本机处理。";
    for (UIView *view in @[_sourceButton, _sourceView, _targetButton, _targetView,
                           _modelButton, _processButton, _status, _resultView, _shareButton]) {
        [stack addArrangedSubview:view];
    }
    [self updateControls];
}

- (void)dealloc {
    if (_modelAccess) [_modelURL stopAccessingSecurityScopedResource];
}

- (void)updateControls {
    _sourceButton.enabled = !_busy;
    _targetButton.enabled = !_busy;
    _modelButton.enabled = !_busy;
    _processButton.enabled = !_busy && _source && _target && _modelURL;
    _shareButton.enabled = !_busy && _result;
}

- (void)selectSource { [self selectPhoto:YES]; }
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
            } else {
                if (source) {
                    self->_source = (UIImage *)object;
                    self->_sourceView.image = self->_source;
                } else {
                    self->_target = (UIImage *)object;
                    self->_targetView.image = self->_target;
                }
                self->_result = nil;
                self->_resultView.image = nil;
                self->_status.text = @"图片已选择。";
            }
            [self updateControls];
        });
    }];
}

- (void)selectModels {
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder] asCopy:NO];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    BOOL access = [url startAccessingSecurityScopedResource];
    if (_modelAccess) [_modelURL stopAccessingSecurityScopedResource];
    _modelURL = url;
    _modelAccess = access;
    _result = nil;
    _resultView.image = nil;
    _status.text = [NSString stringWithFormat:@"模型文件夹：%@", url.lastPathComponent];
    [self updateControls];
}

- (void)process {
    if (!_source || !_target || !_modelURL || _busy) return;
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
                [self updateControls];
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
