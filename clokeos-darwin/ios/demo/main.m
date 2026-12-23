/* Test-App für ClokeOS: gewöhnliches UIKit ohne Storyboard (Text, Knöpfe, Tabelle, Navigation, Scrollen, Eingabe, Dialoge, Zeichnen) */
#import <UIKit/UIKit.h>

@interface DetailController : UIViewController @property (nonatomic, copy) NSString *name; @end
@implementation DetailController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.name;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UIScrollView *s = [UIScrollView new];
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:s];
    UIImageView *i = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"star.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:64]]];
    i.tintColor = UIColor.systemYellowColor;
    i.contentMode = UIViewContentModeCenter;
    UILabel *t = [UILabel new];
    t.text = self.name;
    t.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle1];
    t.textAlignment = NSTextAlignmentCenter;
    UILabel *l = [UILabel new];
    l.numberOfLines = 0;
    l.textColor = UIColor.secondaryLabelColor;
    NSMutableString *m = [NSMutableString string];
    for (int k = 1; k <= 14; k++) [m appendFormat:@"%d. Dieser Absatz bricht um und lässt sich scrollen. Grüße, Ärger und Übermut gehören dazu.\n\n", k];
    l.text = m;
    UIStackView *v = [[UIStackView alloc] initWithArrangedSubviews:@[i, t, l]];
    v.axis = UILayoutConstraintAxisVertical;
    v.spacing = 12;
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [s addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [s.topAnchor constraintEqualToAnchor:self.view.topAnchor], [s.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [s.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [s.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [v.topAnchor constraintEqualToAnchor:s.contentLayoutGuide.topAnchor constant:20], [v.bottomAnchor constraintEqualToAnchor:s.contentLayoutGuide.bottomAnchor constant:-20],
        [v.leadingAnchor constraintEqualToAnchor:s.contentLayoutGuide.leadingAnchor constant:20], [v.trailingAnchor constraintEqualToAnchor:s.contentLayoutGuide.trailingAnchor constant:-20],
        [v.widthAnchor constraintEqualToAnchor:s.frameLayoutGuide.widthAnchor constant:-40]]];
}
@end

@interface ListController : UITableViewController @end
@implementation ListController { NSMutableArray<NSString *> *_items; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Obst";
    self.navigationController.navigationBar.prefersLargeTitles = YES;
    _items = [@[@"Apfel", @"Birne", @"Kirsche", @"Pflaume", @"Quitte", @"Erdbeere", @"Himbeere", @"Brombeere", @"Johannisbeere", @"Stachelbeere", @"Pfirsich", @"Aprikose", @"Mirabelle", @"Traube", @"Feige", @"Holunder"] mutableCopy];
    [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:@"c"];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
    self.navigationItem.leftBarButtonItem = self.editButtonItem;
}
- (void)add {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Neuer Eintrag" message:@"Wie soll er heißen?" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Name"; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Anlegen" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *n = a.textFields.firstObject.text;
        if (!n.length) return;
        [self->_items insertObject:n atIndex:0];
        [self.tableView insertRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:0]] withRowAnimation:UITableViewRowAnimationAutomatic];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return _items.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)p {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c" forIndexPath:p];
    UIListContentConfiguration *k = [c defaultContentConfiguration];
    k.text = _items[p.row];
    k.image = [UIImage systemImageNamed:@"star"];
    c.contentConfiguration = k;
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)p {
    DetailController *d = [DetailController new];
    d.name = _items[p.row];
    [self.navigationController pushViewController:d animated:YES];
}
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)e forRowAtIndexPath:(NSIndexPath *)p {
    if (e != UITableViewCellEditingStyleDelete) return;
    [_items removeObjectAtIndex:p.row];
    [t deleteRowsAtIndexPaths:@[p] withRowAnimation:UITableViewRowAnimationAutomatic];
}
@end

/* gemalt mit Core Graphics; ziehen malt weiter, zwei Finger (Option + ziehen) vergrößern */
@interface DrawView : UIView @end
@implementation DrawView { UIBezierPath *_p; }
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        _p = [UIBezierPath bezierPath];
        _p.lineWidth = 4; _p.lineCapStyle = kCGLineCapRound; _p.lineJoinStyle = kCGLineJoinRound;
        self.backgroundColor = UIColor.secondarySystemBackgroundColor;
        self.layer.cornerRadius = 14;
        self.clipsToBounds = YES;
    }
    return self;
}
- (void)drawRect:(CGRect)r {
    [UIColor.systemTealColor setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(16, 16, 60, 44) cornerRadius:10] fill];
    [@"Hier zeichnen" drawAtPoint:CGPointMake(90, 28) withAttributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:15], NSForegroundColorAttributeName: UIColor.labelColor}];
    [UIColor.systemRedColor setStroke];
    [_p stroke];
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [_p moveToPoint:[t.anyObject locationInView:self]]; }
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [_p addLineToPoint:[t.anyObject locationInView:self]]; [self setNeedsDisplay]; }
@end

@interface FormController : UIViewController <UITextFieldDelegate> @end
@implementation FormController { UILabel *_out; UITextField *_name; UITextView *_note; UIProgressView *_bar; int _n; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Bedienung";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    _out = [UILabel new];
    _out.text = @"Noch nichts gedrückt";
    _out.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    __weak FormController *w = self;
    UIButton *b = [UIButton buttonWithConfiguration:[UIButtonConfiguration filledButtonConfiguration] primaryAction:[UIAction actionWithTitle:@"Zählen" image:nil identifier:nil handler:^(UIAction *a) { [w count]; }]];
    UIButton *c = [UIButton buttonWithType:UIButtonTypeSystem];
    [c setTitle:@"Frage stellen" forState:UIControlStateNormal];
    [c addTarget:self action:@selector(ask) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[b, c]];
    row.spacing = 12; row.distribution = UIStackViewDistributionFillEqually;
    _name = [UITextField new];
    _name.borderStyle = UITextBorderStyleRoundedRect; _name.placeholder = @"Dein Name"; _name.delegate = self; _name.clearButtonMode = UITextFieldViewModeWhileEditing;
    UISwitch *s = [UISwitch new];
    s.on = YES;
    UISegmentedControl *g = [[UISegmentedControl alloc] initWithItems:@[@"Eins", @"Zwei", @"Drei"]];
    g.selectedSegmentIndex = 0;
    UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[g, s]];
    row2.spacing = 12; row2.alignment = UIStackViewAlignmentCenter;
    UISlider *l = [UISlider new];
    l.value = .4;
    [l addTarget:self action:@selector(slide:) forControlEvents:UIControlEventValueChanged];
    _bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _bar.progress = .4;
    _note = [UITextView new];
    _note.text = @"Mehrzeiliger Text.\nMaus, Tastatur, ⌘C und ⌘V gehen wie am Mac.";
    _note.font = [UIFont systemFontOfSize:15];
    _note.layer.borderColor = UIColor.separatorColor.CGColor; _note.layer.borderWidth = 1; _note.layer.cornerRadius = 8;
    DrawView *d = [[DrawView alloc] initWithFrame:CGRectZero];
    UIStackView *v = [[UIStackView alloc] initWithArrangedSubviews:@[_out, row, _name, row2, l, _bar, _note, d]];
    v.axis = UILayoutConstraintAxisVertical; v.spacing = 14;
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:v];
    UILayoutGuide *m = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:m.topAnchor constant:16], [v.leadingAnchor constraintEqualToAnchor:m.leadingAnchor constant:20],
        [v.trailingAnchor constraintEqualToAnchor:m.trailingAnchor constant:-20], [v.bottomAnchor constraintEqualToAnchor:m.bottomAnchor constant:-16],
        [_note.heightAnchor constraintEqualToConstant:80]]];
}
- (void)count { _out.text = [NSString stringWithFormat:@"%d-mal gedrückt", ++_n]; }
- (void)slide:(UISlider *)s { _bar.progress = s.value; _out.text = [NSString stringWithFormat:@"Regler: %.0f %%", s.value * 100]; }
- (void)ask {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Was darf es sein?" message:@"Eine Auswahl von unten" preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *n in @[@"Tee", @"Kaffee"]) [a addAction:[UIAlertAction actionWithTitle:n style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { self->_out.text = [n stringByAppendingString:@" kommt gleich"]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Alles löschen" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { self->_out.text = @"Gelöscht"; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { _out.text = [NSString stringWithFormat:@"Hallo %@!", f.text]; [f resignFirstResponder]; return YES; }
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate> @property (strong, nonatomic) UIWindow *window; @end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UINavigationController *l = [[UINavigationController alloc] initWithRootViewController:[ListController new]];
    l.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Liste" image:[UIImage systemImageNamed:@"list.bullet"] tag:0];
    UINavigationController *f = [[UINavigationController alloc] initWithRootViewController:[FormController new]];
    f.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Bedienung" image:[UIImage systemImageNamed:@"slider.horizontal.3"] tag:1];
    UITabBarController *t = [UITabBarController new];
    t.viewControllers = @[l, f];
    NSString *s = NSProcessInfo.processInfo.environment[@"DEMO_TAB"];
    t.selectedIndex = s.integerValue;
    self.window.rootViewController = t;
    [self.window makeKeyAndVisible];
    return YES;
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); } }
