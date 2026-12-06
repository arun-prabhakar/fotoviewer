//Copyright 2005-2023 Dominic Yu. Some rights reserved.
//This work is licensed under the Creative Commons
//Attribution-NonCommercial-ShareAlike License. To view a copy of this
//license, visit http://creativecommons.org/licenses/by-nc-sa/2.0/ or send
//a letter to Creative Commons, 559 Nathan Abbott Way, Stanford,
//California 94305, USA.

#import "DYCreeveyBrowser.h"
#import "CreeveyMainWindowController.h"
#import "DYCarbonGoodies.h"

@interface DYCreeveyBrowser ()
@property (nonatomic, strong) NSMenu *contextMenu;
@end

@interface DYBrowserCell : NSBrowserCell {
	NSString *title;
	NSInteger _tag;
}
// maintains a title for display (sep. from stringValue), and draws it
@end

@implementation DYBrowserCell

- (void)setTitle:(NSString *)s {
	if (s == title) return;
	title = [s copy];
}
- (NSString *)title {
	return title;
}

- (void)drawInteriorWithFrame:(NSRect)cellFrame inView:(NSView *)controlView {
	NSString *myStringValue = self.stringValue;
	self.stringValue = title ?: @"";
	if (_tag > 0) {
		NSMutableAttributedString *as = [self.attributedStringValue mutableCopy];
		[as applyFontTraits:NSItalicFontMask range:NSMakeRange(0, as.length)];
		self.attributedStringValue = as;
	}
	[super drawInteriorWithFrame:cellFrame inView:controlView];
	self.stringValue = myStringValue;
}

- (void)setTag:(NSInteger)tag {
	_tag = tag;
}

@end

@interface DYCreeveyBrowserMatrix : NSMatrix <NSMenuItemValidation,NSMenuDelegate> {
	NSCell *_contextMenuCell;
	BOOL _contextMenuCellOldHighlighted;
}
@end
@implementation DYCreeveyBrowserMatrix
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
	if (menuItem.action == @selector(selectAll:)) return YES;
	if ([menuItem.target isKindOfClass:[DYCreeveyBrowser class]]) return YES;
	return [super validateMenuItem:menuItem];
}
- (void)selectAll:(id)sender {
	[(CreeveyMainWindowController *)self.window.delegate selectAll:sender]; // to pass it to image matrix
}
- (void)keyDown:(NSEvent *)e {
	unichar c = 0;
	if (e.characters.length == 1)
		c = [e.characters characterAtIndex:0];
	if (c == NSPageUpFunctionKey || c == NSPageDownFunctionKey)
		if (self.frame.size.height > self.superview.frame.size.height)
			[self.superview keyDown:e]; // scroll ourselves
		else
			[(CreeveyMainWindowController *)self.window.delegate fakeKeyDown:e]; // scroll img matrix
	else
		[super keyDown:e];
}

- (DYCreeveyBrowser *)enclosingBrowser {
	NSView *v = self;
	do v = v.superview; while (![v isKindOfClass:[DYCreeveyBrowser class]]);
	return (DYCreeveyBrowser *)v;
}

- (NSMenu *)menuForEvent:(NSEvent *)e {
	NSInteger row, col;
	if (![self getRow:&row column:&col forPoint:[self convertPoint:e.locationInWindow fromView:nil]]) return nil;
	NSMenu *menu = self.enclosingBrowser.contextMenu;
	menu.delegate = self;
	_contextMenuCell = [self cellAtRow:row column:0];
	_contextMenuCellOldHighlighted = _contextMenuCell.highlighted;
	_contextMenuCell.highlighted = YES;
	NSMenuItem *item = [menu itemAtIndex:0];
	item.title = [NSString stringWithFormat:NSLocalizedString(@"Open “%@” in Finder", @"open folder from directory browser context menu"), _contextMenuCell.title];
	item.representedObject = self;
	item.tag = row;
	return menu;
}

- (void)menuDidClose:(NSMenu *)menu {
	_contextMenuCell.highlighted = _contextMenuCellOldHighlighted;
	_contextMenuCell = nil;
}

@end

// for drag-n-drop visual feedback
@interface DYTransparentGreyView : NSView
@end
@implementation DYTransparentGreyView
- (void)drawRect:(NSRect)rect {
	NSRect dropRect = NSInsetRect(self.bounds, 4, 4);
	NSBezierPath *dropPath = [NSBezierPath bezierPathWithRoundedRect:dropRect xRadius:8 yRadius:8];
	[[NSColor.controlAccentColor colorWithAlphaComponent:0.08] setFill];
	[dropPath fill];
	[[NSColor.controlAccentColor colorWithAlphaComponent:0.75] setStroke];
	dropPath.lineWidth = 2.5;
	[dropPath stroke];
}
@end

@implementation DYCreeveyBrowser
{
	DYTransparentGreyView *greyview; // for drag-and-drop
}
@dynamic delegate; // use super.delegate

- (void)openFolderFromContextMenu:(NSMenuItem *)item {
	NSMatrix *m = item.representedObject;
	NSCell *cell = [m cellAtRow:item.tag column:0];
	NSString *filename = cell.stringValue;
// I don't think there's an easy way to catch events/messages to first responder without using a custom matrix class
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
	NSInteger n = [self columnOfMatrix:m];
	[self.delegate browser:self openFolderAtPath:[[self pathToColumn:n] stringByAppendingPathComponent:filename]];
}

- (instancetype)initWithFrame:(NSRect)frameRect {
	if (self = [super initWithFrame:frameRect]) {
		[self setMatrixClass:[DYCreeveyBrowserMatrix class]];
#pragma GCC diagnostic pop
		self.titled = NO;
		self.hasHorizontalScroller = YES;
		[self setCellClass:[DYBrowserCell class]];
		[self.cellPrototype setFont:[NSFont systemFontOfSize:NSFont.smallSystemFontSize]];
		self.allowsEmptySelection = NO;
		self.columnResizingType = NSBrowserUserColumnResizing;
		self.prefersAllColumnUserResizing = NO;
		
		[self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
	}
	return self;
}

- (BOOL)sendAction {
	[self.delegate browserWillSendAction:self];
	return [super sendAction];
}

- (NSMenu *)contextMenu {
	if (!_contextMenu) {
		_contextMenu = [[NSMenu alloc] init];
		NSMenuItem *item = [[NSMenuItem alloc] init];
		item.target = self;
		item.action = @selector(openFolderFromContextMenu:);
		[_contextMenu addItem:item];
	}
	return _contextMenu;
}

#pragma mark dragging stuff
- (NSDragOperation)draggingEntered:(id <NSDraggingInfo>)sender {
    if ([sender.draggingPasteboard.types containsObject:NSPasteboardTypeFileURL]) {
        if (sender.draggingSourceOperationMask & NSDragOperationGeneric) {
			if (!greyview) greyview = [[DYTransparentGreyView alloc] initWithFrame:NSZeroRect];
			greyview.frame = self.bounds;
			[self addSubview:greyview];
            return NSDragOperationGeneric;
        }
    }
    return NSDragOperationNone;
}

- (BOOL)wantsPeriodicDraggingUpdates {
	return NO;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender
{
	if (sender.draggingSourceOperationMask & NSDragOperationGeneric) {
		return NSDragOperationGeneric;
	}
	return NSDragOperationNone;
}

- (void)draggingExited:(id <NSDraggingInfo>)sender {
	[greyview removeFromSuperview];
}

- (BOOL)prepareForDragOperation:(id <NSDraggingInfo>)sender {
	[greyview removeFromSuperview];
	return YES;
}

- (BOOL)performDragOperation:(id <NSDraggingInfo>)sender {
	NSPasteboard *pboard = sender.draggingPasteboard;
	NSArray *urlc = @[[NSURL class]];
	if ((sender.draggingSourceOperationMask & NSDragOperationGeneric)
		&& [pboard canReadObjectForClasses:urlc options:NULL]) {
		NSArray *files = [pboard readObjectsForClasses:urlc options:NULL].asFilePaths;
        [(CreeveyMainWindowController *)self.window.delegate openFiles:files withSlideshow:NO];
    }
    return YES;
}

@end

#pragma mark - Finder-Style Sidebar

@interface DYSidebarNode : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy, nullable) NSString *path;
@property (nonatomic, copy, nullable) NSString *symbolName;
@property (nonatomic) BOOL isGroup;
@property (nonatomic) BOOL isExpandable;
@property (nonatomic) BOOL isLoading;
@property (nonatomic, strong, nullable) NSArray<DYSidebarNode *> *children;
@end

@implementation DYSidebarNode
@end

@implementation DYSidebarController {
	NSArray<DYSidebarNode *> *_roots;
	BOOL _suppressSelectionCallback;
}

- (instancetype)init {
	if (self = [super init]) {
		[self buildRoots];
		[self setupViews];
		NSNotificationCenter *wsnc = NSWorkspace.sharedWorkspace.notificationCenter;
		[wsnc addObserver:self selector:@selector(volumesChanged:) name:NSWorkspaceDidMountNotification object:nil];
		[wsnc addObserver:self selector:@selector(volumesChanged:) name:NSWorkspaceDidUnmountNotification object:nil];
		[wsnc addObserver:self selector:@selector(volumesChanged:) name:NSWorkspaceDidRenameVolumeNotification object:nil];
	}
	return self;
}

- (void)dealloc {
	[NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
}

- (void)volumesChanged:(NSNotification *)note {
	[self buildRoots];
	[_outlineView reloadData];
	[_outlineView expandItem:_roots[0]];
	[_outlineView expandItem:_roots[1]];
}

- (void)buildRoots {
	NSString *home = NSHomeDirectory();
	NSArray<NSDictionary *> *favSpecs = @[
		@{@"title": NSLocalizedString(@"Pictures", @""), @"path": [home stringByAppendingPathComponent:@"Pictures"], @"icon": @"photo.on.rectangle"},
		@{@"title": NSLocalizedString(@"Desktop", @""), @"path": [home stringByAppendingPathComponent:@"Desktop"], @"icon": @"menubar.dock.rectangle"},
		@{@"title": NSLocalizedString(@"Downloads", @""), @"path": [home stringByAppendingPathComponent:@"Downloads"], @"icon": @"arrow.down.circle"},
		@{@"title": NSLocalizedString(@"Home", @""), @"path": home, @"icon": @"house"},
	];
	NSMutableArray<DYSidebarNode *> *favChildren = [NSMutableArray array];
	NSFileManager *fm = NSFileManager.defaultManager;
	for (NSDictionary *spec in favSpecs) {
		BOOL isDir = NO;
		if ([fm fileExistsAtPath:spec[@"path"] isDirectory:&isDir] && isDir) {
			DYSidebarNode *n = [[DYSidebarNode alloc] init];
			n.title = spec[@"title"];
			n.path = spec[@"path"];
			n.symbolName = spec[@"icon"];
			[favChildren addObject:n];
		}
	}

	DYSidebarNode *favoritesGroup = [[DYSidebarNode alloc] init];
	favoritesGroup.title = NSLocalizedString(@"Favorites", @"sidebar section");
	favoritesGroup.isGroup = YES;
	favoritesGroup.children = favChildren;

	NSMutableArray<DYSidebarNode *> *locChildren = [NSMutableArray array];

	DYSidebarNode *homeFolder = [[DYSidebarNode alloc] init];
	homeFolder.title = home.lastPathComponent;
	homeFolder.path = home;
	homeFolder.symbolName = @"folder";
	homeFolder.isExpandable = YES;
	[locChildren addObject:homeFolder];

	NSArray<NSURL *> *volumes = [fm mountedVolumeURLsIncludingResourceValuesForKeys:@[
		NSURLVolumeNameKey,
		NSURLVolumeIsInternalKey,
		NSURLVolumeIsEjectableKey,
		NSURLVolumeIsRemovableKey,
	] options:NSVolumeEnumerationSkipHiddenVolumes];
	for (NSURL *volURL in volumes) {
		NSString *volName = nil;
		NSNumber *isInternal = nil, *isEjectable = nil, *isRemovable = nil;
		[volURL getResourceValue:&volName forKey:NSURLVolumeNameKey error:nil];
		[volURL getResourceValue:&isInternal forKey:NSURLVolumeIsInternalKey error:nil];
		[volURL getResourceValue:&isEjectable forKey:NSURLVolumeIsEjectableKey error:nil];
		[volURL getResourceValue:&isRemovable forKey:NSURLVolumeIsRemovableKey error:nil];

		DYSidebarNode *volNode = [[DYSidebarNode alloc] init];
		volNode.title = volName.length ? volName : volURL.lastPathComponent;
		volNode.path = volURL.path;
		BOOL external = (isInternal && !isInternal.boolValue) || isEjectable.boolValue || isRemovable.boolValue;
		volNode.symbolName = external ? @"externaldrive" : @"internaldrive";
		volNode.isExpandable = YES;
		[locChildren addObject:volNode];
	}

	DYSidebarNode *locationsGroup = [[DYSidebarNode alloc] init];
	locationsGroup.title = NSLocalizedString(@"Locations", @"sidebar section");
	locationsGroup.isGroup = YES;
	locationsGroup.children = locChildren;

	_roots = @[favoritesGroup, locationsGroup];
}

- (void)setupViews {
	NSOutlineView *ov = [[NSOutlineView alloc] initWithFrame:NSZeroRect];
	ov.style = NSTableViewStyleSourceList;
	ov.floatsGroupRows = NO;
	ov.headerView = nil;
	ov.rowHeight = 26.0;
	ov.indentationPerLevel = 14.0;
	ov.backgroundColor = NSColor.clearColor;
	ov.dataSource = self;
	ov.delegate = self;

	NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"SidebarCol"];
	col.resizingMask = NSTableColumnAutoresizingMask;
	[ov addTableColumn:col];
	ov.outlineTableColumn = col;

	NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	sv.documentView = ov;
	sv.hasVerticalScroller = YES;
	sv.autohidesScrollers = YES;
	sv.drawsBackground = NO;
	sv.borderType = NSNoBorder;
	sv.translatesAutoresizingMaskIntoConstraints = NO;

	_outlineView = ov;
	_scrollView = sv;

	[ov expandItem:_roots[0]];
	[ov expandItem:_roots[1]];
}

- (NSArray<DYSidebarNode *> *)subfoldersForPath:(NSString *)path {
	if (!path) return @[];
	NSFileManager *fm = NSFileManager.defaultManager;
	NSURL *url = [NSURL fileURLWithPath:path isDirectory:YES];
	NSArray<NSURL *> *urls = [fm contentsOfDirectoryAtURL:url
							  includingPropertiesForKeys:@[NSURLIsDirectoryKey, NSURLIsPackageKey]
												 options:NSDirectoryEnumerationSkipsHiddenFiles
												   error:nil];
	NSMutableArray<DYSidebarNode *> *result = [NSMutableArray array];
	for (NSURL *childURL in urls) {
		NSNumber *isDir = nil, *isPkg = nil;
		[childURL getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
		[childURL getResourceValue:&isPkg forKey:NSURLIsPackageKey error:nil];
		if (isDir.boolValue && !isPkg.boolValue) {
			DYSidebarNode *n = [[DYSidebarNode alloc] init];
			n.title = childURL.lastPathComponent;
			n.path = childURL.path;
			n.symbolName = @"folder";
			n.isExpandable = YES;
			[result addObject:n];
		}
	}
	[result sortUsingComparator:^NSComparisonResult(DYSidebarNode *a, DYSidebarNode *b) {
		return [a.title localizedStandardCompare:b.title];
	}];
	return result;
}

- (void)selectPath:(NSString *)path {
	if (!path.length) return;
	_suppressSelectionCallback = YES;
	// Match Favorites first, then Locations
	for (DYSidebarNode *group in _roots) {
		for (DYSidebarNode *item in group.children) {
			if ([item.path isEqualToString:path]) {
				NSInteger row = [_outlineView rowForItem:item];
				if (row >= 0) {
					[_outlineView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
					[_outlineView scrollRowToVisible:row];
				}
				_suppressSelectionCallback = NO;
				return;
			}
		}
	}
	[_outlineView deselectAll:nil];
	_suppressSelectionCallback = NO;
}

#pragma mark - NSOutlineViewDataSource & Delegate

- (NSInteger)outlineView:(NSOutlineView *)outlineView numberOfChildrenOfItem:(id)item {
	if (!item) return _roots.count;
	DYSidebarNode *node = item;
	if (!node.isGroup && ![outlineView isItemExpanded:item]) {
		return node.children ? node.children.count : 0;
	}
	if (!node.children && node.isExpandable && !node.isLoading) {
		node.isLoading = YES;
		node.children = @[];
		NSString *path = [node.path copy];
		__weak typeof(self) weakSelf = self;
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
			NSArray<DYSidebarNode *> *loaded = [weakSelf subfoldersForPath:path];
			dispatch_async(dispatch_get_main_queue(), ^{
				node.children = loaded ?: @[];
				node.isLoading = NO;
				[weakSelf.outlineView reloadItem:node reloadChildren:YES];
			});
		});
	}
	return node.children.count;
}

- (id)outlineView:(NSOutlineView *)outlineView child:(NSInteger)index ofItem:(id)item {
	if (!item) return _roots[index];
	DYSidebarNode *node = item;
	return node.children[index];
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isItemExpandable:(id)item {
	DYSidebarNode *node = item;
	return node.isGroup || node.isExpandable;
}

- (BOOL)outlineView:(NSOutlineView *)outlineView isGroupItem:(id)item {
	return ((DYSidebarNode *)item).isGroup;
}

- (BOOL)outlineView:(NSOutlineView *)outlineView shouldSelectItem:(id)item {
	return !((DYSidebarNode *)item).isGroup;
}

- (NSView *)outlineView:(NSOutlineView *)outlineView viewForTableColumn:(NSTableColumn *)tableColumn item:(id)item {
	DYSidebarNode *node = item;
	if (node.isGroup) {
		NSTextField *header = [outlineView makeViewWithIdentifier:@"GroupCell" owner:self];
		if (!header) {
			header = [NSTextField labelWithString:@""];
			header.identifier = @"GroupCell";
			header.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
			header.textColor = NSColor.secondaryLabelColor;
		}
		header.stringValue = node.title;
		return header;
	}
	NSTableCellView *cell = [outlineView makeViewWithIdentifier:@"ItemCell" owner:self];
	if (!cell) {
		cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 200, 26)];
		cell.identifier = @"ItemCell";

		NSImageView *iv = [[NSImageView alloc] initWithFrame:NSZeroRect];
		iv.translatesAutoresizingMaskIntoConstraints = NO;
		iv.contentTintColor = NSColor.controlAccentColor;
		[cell addSubview:iv];
		cell.imageView = iv;

		NSTextField *tf = [NSTextField labelWithString:@""];
		tf.translatesAutoresizingMaskIntoConstraints = NO;
		tf.lineBreakMode = NSLineBreakByTruncatingTail;
		tf.font = [NSFont systemFontOfSize:13];
		[cell addSubview:tf];
		cell.textField = tf;

		[NSLayoutConstraint activateConstraints:@[
			[iv.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
			[iv.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
			[iv.widthAnchor constraintEqualToConstant:16],
			[iv.heightAnchor constraintEqualToConstant:16],
			[tf.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:6],
			[tf.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4],
			[tf.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
		]];
	}
	cell.textField.stringValue = node.title ?: @"";
	cell.imageView.image = node.symbolName
		? [NSImage imageWithSystemSymbolName:node.symbolName accessibilityDescription:node.title]
		: nil;
	return cell;
}

- (void)outlineViewSelectionDidChange:(NSNotification *)notification {
	if (_suppressSelectionCallback) return;
	NSInteger row = _outlineView.selectedRow;
	if (row < 0) return;
	DYSidebarNode *node = [_outlineView itemAtRow:row];
	if (node.path && self.onSelectPath) {
		self.onSelectPath(node.path);
	}
}

@end
