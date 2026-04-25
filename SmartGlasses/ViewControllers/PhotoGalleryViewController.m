//
//  PhotoGalleryViewController.m
//  SmartGlasses
//
//  Галерея фотографий из Documents/TARSPhotos/.
//  Сетка миниатюр, тап → полноэкранный просмотр с зумом и кнопкой «Поделиться».
//

#import "PhotoGalleryViewController.h"
#import <ImageIO/ImageIO.h>

static NSString *const kCellID = @"PhotoCell";

/// Папка с фото TARS (совпадает с путём в GlassesSDKWrapper)
static NSString *TARSPhotosDirectory(void) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"TARSPhotos"];
}

#pragma mark - Ячейка миниатюры

@interface TARSPhotoCell : UICollectionViewCell
@property (nonatomic, strong) UIImageView *imageView;
@end

@implementation TARSPhotoCell

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _imageView = [[UIImageView alloc] initWithFrame:self.contentView.bounds];
        _imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _imageView.contentMode = UIViewContentModeScaleAspectFill;
        _imageView.clipsToBounds = YES;
        _imageView.layer.cornerRadius = 6;
        [self.contentView addSubview:_imageView];
    }
    return self;
}

@end

#pragma mark - Зум-делегат для полноэкранного просмотра

/// Минимальный делегат UIScrollView — возвращает imageView для зума
@interface TARSPhotoZoomDelegate : NSObject <UIScrollViewDelegate>
@property (nonatomic, weak) UIImageView *imageView;
@end

@implementation TARSPhotoZoomDelegate
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return self.imageView;
}
@end

#pragma mark - Детальный просмотр фото

@interface TARSPhotoDetailViewController : UIViewController
@property (nonatomic, strong) UIImage *image;
@property (nonatomic, copy) NSString *filePath;
@property (nonatomic, strong) TARSPhotoZoomDelegate *zoomDelegate; // сильная ссылка — удерживаем делегат
@end

@implementation TARSPhotoDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    [self buildUI];
}

- (void)buildUI {
    // Прокрутка с зумом
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    scroll.minimumZoomScale = 1.0;
    scroll.maximumZoomScale = 4.0;
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.showsVerticalScrollIndicator = NO;

    UIImageView *iv = [[UIImageView alloc] initWithImage:self.image];
    iv.contentMode = UIViewContentModeScaleAspectFit;
    iv.frame = self.view.bounds;
    iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [scroll addSubview:iv];

    // Делегат зума должен жить столько же сколько scroll view
    TARSPhotoZoomDelegate *zoomDelegate = [[TARSPhotoZoomDelegate alloc] init];
    zoomDelegate.imageView = iv;
    scroll.delegate = zoomDelegate;
    self.zoomDelegate = zoomDelegate; // удерживаем strong-ссылкой

    [self.view addSubview:scroll];

    // Кнопка закрытия
    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    closeBtn.titleLabel.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];
    closeBtn.tintColor = [UIColor whiteColor];
    closeBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [closeBtn addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:closeBtn];

    // Кнопка «Поделиться»
    UIButton *shareBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [shareBtn setTitle:@"Поделиться" forState:UIControlStateNormal];
    shareBtn.tintColor = [UIColor whiteColor];
    shareBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [shareBtn addTarget:self action:@selector(shareTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:shareBtn];

    // Имя файла
    UILabel *nameLbl = [[UILabel alloc] init];
    nameLbl.text = self.filePath.lastPathComponent;
    nameLbl.textColor = [[UIColor whiteColor] colorWithAlphaComponent:0.6];
    nameLbl.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption2];
    nameLbl.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:nameLbl];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [closeBtn.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
        [closeBtn.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],

        [shareBtn.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16],
        [shareBtn.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],

        [nameLbl.bottomAnchor constraintEqualToAnchor:shareBtn.topAnchor constant:-8],
        [nameLbl.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
    ]];
}

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)shareTapped {
    NSURL *fileURL = [NSURL fileURLWithPath:self.filePath];
    UIActivityViewController *share = [[UIActivityViewController alloc]
        initWithActivityItems:@[fileURL]
        applicationActivities:nil];
    [self presentViewController:share animated:YES completion:nil];
}

@end

#pragma mark - PhotoGalleryViewController

@interface PhotoGalleryViewController ()

/// Отсортированные пути к файлам (новые сверху)
@property (nonatomic, strong) NSArray<NSString *> *photoPaths;

/// Кэш миниатюр (path → UIImage)
@property (nonatomic, strong) NSCache<NSString *, UIImage *> *thumbnailCache;

/// Фоновая очередь для декодирования изображений
@property (nonatomic, strong) dispatch_queue_t decodeQueue;

@end

@implementation PhotoGalleryViewController

#pragma mark - Инициализация

- (instancetype)init {
    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    CGFloat gap = 2;
    CGFloat side = (UIScreen.mainScreen.bounds.size.width - gap * 4) / 3.0;
    layout.itemSize = CGSizeMake(side, side);
    layout.minimumLineSpacing = gap;
    layout.minimumInteritemSpacing = gap;
    layout.sectionInset = UIEdgeInsetsMake(gap, gap, gap, gap);

    self = [super initWithCollectionViewLayout:layout];
    if (self) {
        _thumbnailCache = [[NSCache alloc] init];
        _thumbnailCache.countLimit = 150;
        // ~300×300×4 байт = 360 КБ на миниатюру; 30 МБ позволяет ~83 миниатюры
        _thumbnailCache.totalCostLimit = 30 * 1024 * 1024;
        _decodeQueue = dispatch_queue_create("tars.photo.decode", DISPATCH_QUEUE_CONCURRENT);
    }
    return self;
}

#pragma mark - Жизненный цикл

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Фото с очков";
    self.collectionView.backgroundColor = [UIColor systemBackgroundColor];
    [self.collectionView registerClass:[TARSPhotoCell class] forCellWithReuseIdentifier:kCellID];

    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                      target:self
                                                      action:@selector(closeTapped)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self loadPhotoPathsAsync];
}

#pragma mark - Загрузка списка файлов

/// Читает список файлов в фоне, обновляет collection view на main thread
- (void)loadPhotoPathsAsync {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSString *> *paths = [self buildSortedPhotoPaths];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.photoPaths = paths;
            [self.collectionView reloadData];
            [self showEmptyState:paths.count == 0];
        });
    });
}

/// Синхронно строит отсортированный массив путей — вызывается только из фонового потока
- (NSArray<NSString *> *)buildSortedPhotoPaths {
    NSString *dir = TARSPhotosDirectory();
    NSError *error;
    NSArray<NSString *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:&error];

    if (error || files.count == 0) return @[];

    // Только JPEG; имя файла = дата → обратная лексикографическая сортировка = новые сверху
    NSArray<NSString *> *jpgs = [files filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"self ENDSWITH[c] '.jpg'"]];
    NSArray<NSString *> *sorted = [jpgs sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [b compare:a];
    }];

    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:sorted.count];
    for (NSString *name in sorted) {
        [paths addObject:[dir stringByAppendingPathComponent:name]];
    }
    return [paths copy];
}

- (void)showEmptyState:(BOOL)empty {
    if (!empty) {
        self.collectionView.backgroundView = nil;
        return;
    }
    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = @"Фотографий пока нет.\nСделайте фото двойным тапом по очкам\nили скажите «сделай фото».";
    lbl.numberOfLines = 0;
    lbl.textAlignment = NSTextAlignmentCenter;
    lbl.textColor = [UIColor secondaryLabelColor];
    lbl.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.collectionView.backgroundView = lbl;
}

#pragma mark - UICollectionViewDataSource

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return (NSInteger)self.photoPaths.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView
                  cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    TARSPhotoCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:kCellID forIndexPath:indexPath];
    NSString *path = self.photoPaths[(NSUInteger)indexPath.item];

    UIImage *cached = [self.thumbnailCache objectForKey:path];
    if (cached) {
        cell.imageView.image = cached;
        return cell;
    }

    cell.imageView.image = nil;
    dispatch_async(self.decodeQueue, ^{
        UIImage *img = [self thumbnailForPath:path];
        if (!img) return;

        // Стоимость кэша: ширина × высота × 4 байта (BGRA)
        NSUInteger cost = (NSUInteger)(img.size.width * img.size.height * 4);
        [self.thumbnailCache setObject:img forKey:path cost:cost];

        dispatch_async(dispatch_get_main_queue(), ^{
            // Проверяем что ячейка не переиспользовалась
            NSIndexPath *current = [collectionView indexPathForCell:cell];
            if (current && current.item == indexPath.item) {
                cell.imageView.image = img;
            }
        });
    });

    return cell;
}

/// Thumbnail 300 px без загрузки полного изображения в память
- (nullable UIImage *)thumbnailForPath:(NSString *)path {
    NSDictionary *opts = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @300,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
    };
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!src) return nil;
    CGImageRef cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    if (!cgImg) return nil;
    UIImage *result = [UIImage imageWithCGImage:cgImg];
    CGImageRelease(cgImg);
    return result;
}

#pragma mark - UICollectionViewDelegate

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    NSString *path = self.photoPaths[(NSUInteger)indexPath.item];
    UIImage *img = [UIImage imageWithContentsOfFile:path];
    if (!img) return;

    TARSPhotoDetailViewController *detail = [[TARSPhotoDetailViewController alloc] init];
    detail.image = img;
    detail.filePath = path;
    detail.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:detail animated:YES completion:nil];
}

#pragma mark - Действия

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
