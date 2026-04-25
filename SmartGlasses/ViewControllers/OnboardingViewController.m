//
//  OnboardingViewController.m
//  SmartGlasses
//
//  Свайпаемый онбординг: 3 слайда + запрос разрешений на последнем шаге.
//

#import "OnboardingViewController.h"
#import "TARSDesign.h"
#import <Speech/Speech.h>
#import <AVFoundation/AVFoundation.h>

#pragma mark - Модель слайда

@interface TARSOnboardingSlide : NSObject
@property (nonatomic, copy) NSString *systemImageName;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *body;
@property (nonatomic, strong) UIColor *iconTint;
@end

@implementation TARSOnboardingSlide
+ (instancetype)slideImage:(NSString *)img title:(NSString *)title body:(NSString *)body tint:(UIColor *)tint {
    TARSOnboardingSlide *s = [[TARSOnboardingSlide alloc] init];
    s.systemImageName = img; s.title = title; s.body = body; s.iconTint = tint;
    return s;
}
@end

#pragma mark - Ячейка слайда

@interface TARSSlideCell : UICollectionViewCell
- (void)configureWithSlide:(TARSOnboardingSlide *)slide;
@end

@implementation TARSSlideCell {
    UIImageView *_iconView;
    UILabel     *_titleLabel;
    UILabel     *_bodyLabel;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;

    // Иконка
    UIImageViewSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:64
                                                                                          weight:UIImageSymbolWeightLight];
    _iconView = [[UIImageView alloc] init];
    _iconView.preferredSymbolConfiguration = cfg;
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;

    // Заголовок
    _titleLabel = [[UILabel alloc] init];
    _titleLabel.font = TARS_FONT_HERO;
    _titleLabel.textColor = TARS_TEXT;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.numberOfLines = 2;
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;

    // Тело
    _bodyLabel = [[UILabel alloc] init];
    _bodyLabel.font = TARS_FONT_BODY;
    _bodyLabel.textColor = TARS_TEXT_DIM;
    _bodyLabel.textAlignment = NSTextAlignmentCenter;
    _bodyLabel.numberOfLines = 0;
    _bodyLabel.translatesAutoresizingMaskIntoConstraints = NO;

    [self.contentView addSubview:_iconView];
    [self.contentView addSubview:_titleLabel];
    [self.contentView addSubview:_bodyLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_iconView.centerXAnchor constraintEqualToAnchor:self.contentView.centerXAnchor],
        [_iconView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor constant:-80],
        [_iconView.widthAnchor  constraintEqualToConstant:80],
        [_iconView.heightAnchor constraintEqualToConstant:80],

        [_titleLabel.topAnchor    constraintEqualToAnchor:_iconView.bottomAnchor constant:32],
        [_titleLabel.leadingAnchor  constraintEqualToAnchor:self.contentView.leadingAnchor  constant:24],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-24],

        [_bodyLabel.topAnchor    constraintEqualToAnchor:_titleLabel.bottomAnchor constant:14],
        [_bodyLabel.leadingAnchor  constraintEqualToAnchor:self.contentView.leadingAnchor  constant:32],
        [_bodyLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-32],
    ]];
    return self;
}

- (void)configureWithSlide:(TARSOnboardingSlide *)slide {
    _iconView.image = [UIImage systemImageNamed:slide.systemImageName];
    _iconView.tintColor = slide.iconTint;
    _titleLabel.text = slide.title;
    _bodyLabel.text  = slide.body;
}

@end

#pragma mark - OnboardingViewController

@interface OnboardingViewController () <UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDelegateFlowLayout>
@property (nonatomic, strong) NSArray<TARSOnboardingSlide *> *slides;
@property (nonatomic, strong) UICollectionView  *collectionView;
@property (nonatomic, strong) UIPageControl     *pageControl;
@property (nonatomic, strong) UIButton          *actionButton;
@property (nonatomic, assign) NSInteger          currentPage;
@end

static NSString *const kCellID = @"SlideCell";

@implementation OnboardingViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = TARS_BG;
    [self _buildSlides];
    [self _buildUI];
}

- (void)_buildSlides {
    self.slides = @[
        [TARSOnboardingSlide slideImage:@"mic.fill"
                                  title:@"Скажи «ТАРС»"
                                   body:@"Встроенное распознавание всегда слушает офлайн. Услышит — бипнет. Говори запрос."
                                   tint:TARS_ACCENT],
        [TARSOnboardingSlide slideImage:@"camera.viewfinder"
                                  title:@"Двойной тап"
                                   body:@"Очки снимают кадр. TARS описывает что видит — или отвечает на твой голосовой вопрос."
                                   tint:TARS_OK],
        [TARSOnboardingSlide slideImage:@"eyeglasses"
                                  title:@"Готово к работе"
                                   body:@"Нужен доступ к микрофону и распознаванию речи. Без этого TARS не услышит тебя."
                                   tint:TARS_WARN],
    ];
}

- (void)_buildUI {
    // ── Collection view (слайды) ──────────────────────────────────────────────
    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    layout.scrollDirection    = UICollectionViewScrollDirectionHorizontal;
    layout.minimumLineSpacing = 0;

    _collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    _collectionView.translatesAutoresizingMaskIntoConstraints = NO;
    _collectionView.backgroundColor = UIColor.clearColor;
    _collectionView.pagingEnabled   = YES;
    _collectionView.showsHorizontalScrollIndicator = NO;
    _collectionView.dataSource = self;
    _collectionView.delegate   = self;
    [_collectionView registerClass:[TARSSlideCell class] forCellWithReuseIdentifier:kCellID];
    [self.view addSubview:_collectionView];

    // ── Индикатор страниц ─────────────────────────────────────────────────────
    _pageControl = [[UIPageControl alloc] init];
    _pageControl.translatesAutoresizingMaskIntoConstraints = NO;
    _pageControl.numberOfPages = (NSInteger)self.slides.count;
    _pageControl.currentPage   = 0;
    _pageControl.pageIndicatorTintColor        = TARS_TEXT_MUTED;
    _pageControl.currentPageIndicatorTintColor = TARS_ACCENT;
    [_pageControl addTarget:self action:@selector(_pageDotTapped:) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_pageControl];

    // ── Кнопка действия ───────────────────────────────────────────────────────
    _actionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _actionButton.translatesAutoresizingMaskIntoConstraints = NO;
    _actionButton.backgroundColor = TARS_ACCENT;
    _actionButton.layer.cornerRadius = TARS_RADIUS;
    [_actionButton setTitle:@"Далее" forState:UIControlStateNormal];
    [_actionButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _actionButton.titleLabel.font = TARS_FONT_TITLE;
    [_actionButton addTarget:self action:@selector(_actionTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_actionButton];

    // ── Кнопка пропустить ─────────────────────────────────────────────────────
    UIButton *skipBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    skipBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [skipBtn setTitle:@"Пропустить" forState:UIControlStateNormal];
    [skipBtn setTitleColor:TARS_TEXT_MUTED forState:UIControlStateNormal];
    skipBtn.titleLabel.font = TARS_FONT_CAPTION;
    [skipBtn addTarget:self action:@selector(_skipTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:skipBtn];

    // ── Логотип ────────────────────────────────────────────────────────────────
    UILabel *logo = [[UILabel alloc] init];
    logo.translatesAutoresizingMaskIntoConstraints = NO;
    logo.text = @"TARS";
    logo.font = TARS_FONT_LABEL;
    logo.textColor = TARS_TEXT_MUTED;
    logo.letterSpacing = 3.0;
    [self.view addSubview:logo];

    // ── Constraints ────────────────────────────────────────────────────────────
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [logo.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16],
        [logo.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],

        [_collectionView.topAnchor    constraintEqualToAnchor:logo.bottomAnchor constant:8],
        [_collectionView.leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor],
        [_collectionView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_collectionView.bottomAnchor constraintEqualToAnchor:_pageControl.topAnchor constant:-8],

        [_pageControl.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_pageControl.bottomAnchor  constraintEqualToAnchor:_actionButton.topAnchor constant:-20],

        [_actionButton.leadingAnchor  constraintEqualToAnchor:self.view.leadingAnchor  constant:TARS_MARGIN],
        [_actionButton.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-TARS_MARGIN],
        [_actionButton.bottomAnchor   constraintEqualToAnchor:skipBtn.topAnchor constant:-12],
        [_actionButton.heightAnchor   constraintEqualToConstant:52],

        [skipBtn.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [skipBtn.bottomAnchor  constraintEqualToAnchor:safe.bottomAnchor constant:-12],
    ]];
}

// UILabel letterSpacing через associated objects не работает — используем attributed string
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Логотип с трекингом
    for (UIView *v in self.view.subviews) {
        if ([v isKindOfClass:[UILabel class]]) {
            UILabel *l = (UILabel *)v;
            if ([l.text isEqualToString:@"TARS"]) {
                NSMutableAttributedString *attr = [[NSMutableAttributedString alloc]
                    initWithString:@"TARS"
                        attributes:@{
                            NSKernAttributeName: @3.0,
                            NSFontAttributeName: TARS_FONT_LABEL,
                            NSForegroundColorAttributeName: TARS_TEXT_MUTED,
                        }];
                l.attributedText = attr;
            }
        }
    }
}

#pragma mark - UICollectionViewDataSource

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)s {
    return (NSInteger)self.slides.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)ip {
    TARSSlideCell *cell = [cv dequeueReusableCellWithReuseIdentifier:kCellID forIndexPath:ip];
    [cell configureWithSlide:self.slides[(NSUInteger)ip.item]];
    return cell;
}

- (CGSize)collectionView:(UICollectionView *)cv layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)ip {
    return cv.bounds.size;
}

#pragma mark - UIScrollViewDelegate

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    NSInteger page = (NSInteger)(scrollView.contentOffset.x / scrollView.bounds.size.width);
    [self _goToPage:page];
}

#pragma mark - Навигация

- (void)_pageDotTapped:(UIPageControl *)pc {
    [self _scrollToPage:pc.currentPage animated:YES];
    [self _goToPage:pc.currentPage];
}

- (void)_goToPage:(NSInteger)page {
    self.currentPage = page;
    self.pageControl.currentPage = page;
    BOOL isLast = (page == (NSInteger)self.slides.count - 1);
    [self.actionButton setTitle:isLast ? @"Разрешить доступ" : @"Далее"
                        forState:UIControlStateNormal];
}

- (void)_scrollToPage:(NSInteger)page animated:(BOOL)animated {
    CGFloat x = (CGFloat)page * self.collectionView.bounds.size.width;
    [self.collectionView setContentOffset:CGPointMake(x, 0) animated:animated];
}

- (void)_actionTapped {
    NSInteger nextPage = self.currentPage + 1;
    if (nextPage < (NSInteger)self.slides.count) {
        [self _scrollToPage:nextPage animated:YES];
        [self _goToPage:nextPage];
    } else {
        [self _requestPermissionsAndFinish];
    }
}

- (void)_skipTapped {
    [self _finish];
}

- (void)_requestPermissionsAndFinish {
    self.actionButton.enabled = NO;
    [self.actionButton setTitle:@"Запрашиваем доступ..." forState:UIControlStateNormal];

    [SFSpeechRecognizer requestAuthorization:^(SFSpeechRecognizerAuthorizationStatus status) {
        [[AVAudioSession sharedInstance] requestRecordPermission:^(BOOL granted) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self _finish];
            });
        }];
    }];
}

- (void)_finish {
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kTARSOnboardingDoneKey];
    if (self.onFinish) self.onFinish();
}

@end
