//Copyright 2005-2023 Dominic Yu. Some rights reserved.
//This work is licensed under the Creative Commons
//Attribution-NonCommercial-ShareAlike License. To view a copy of this
//license, visit http://creativecommons.org/licenses/by-nc-sa/2.0/ or send
//a letter to Creative Commons, 559 Nathan Abbott Way, Stanford,
//California 94305, USA.

@import Quartz;
#import "CreeveyMainWindowController.h"
#import "DYCarbonGoodies.h"
#import "NSMutableArray+DYMovable.h"
#import "DirBrowserDelegate.h"
#import "DYFileWatcher.h"

#import "CreeveyController.h"
#import "DYCreeveyBrowser.h"
#import "DYImageCache.h"
#import "DYWrappingMatrix.h"
#import <sys/stat.h>
#include <sys/attr.h>
#import "DYExiftags.h"

@implementation NSString (DateModifiedCompare)

/* Using file attributes to sort file paths and then rely on the sort order staying the same
 * is somewhat dangerous because the file might have been modified (changing the modification date)
 * or moved (making the path invalid). We try to mitigate this by watching for changes to the filesystem. */

- (NSComparisonResult)lastPathComponentCompare:(NSString *)other {
	NSString *aName = self.lastPathComponent, *bName = other.lastPathComponent;
	NSComparisonResult result = [aName localizedStandardCompare:bName];
	if (result != NSOrderedSame)
		return result;
	return [self localizedStandardCompare:other];
}

- (NSComparisonResult)dateModifiedCompare:(NSString *)other
{
	struct stat aBuf, bBuf;
	if (stat(self.fileSystemRepresentation, &aBuf) == 0 &&
		stat(other.fileSystemRepresentation, &bBuf) == 0) {
		time_t aTime = aBuf.st_mtimespec.tv_sec;
		time_t bTime = bBuf.st_mtimespec.tv_sec;
		if (aTime != bTime)
			return aTime < bTime ? NSOrderedAscending : NSOrderedDescending;
	}
	// use file name comparison as fallback; filenames are guaranteed to be unique, but mod times are not
	return [self localizedStandardCompare:other];
}

- (NSComparisonResult)fileSizeCompare:(NSString *)other {
	struct stat aBuf, bBuf;
	if (stat(self.fileSystemRepresentation, &aBuf) == 0 &&
		stat(other.fileSystemRepresentation, &bBuf) == 0) {
		off_t aSize = aBuf.st_size;
		off_t bSize = bBuf.st_size;
		if (aSize != bSize)
			return aSize < bSize ? NSOrderedAscending : NSOrderedDescending;
	}
	return [self localizedStandardCompare:other];
}

- (NSComparisonResult)fileTypeCompare:(NSString *)other {
	NSString *aPath = ResolveAliasToPath(self);
	NSString *bPath = ResolveAliasToPath(other);
	NSString *aType = aPath.pathExtension.lowercaseString ?: NSHFSTypeOfFile(aPath);
	NSString *bType = bPath.pathExtension.lowercaseString ?: NSHFSTypeOfFile(bPath);
	if (aType != bType) {
		if (!aType) return NSOrderedAscending;
		if (!bType) return NSOrderedDescending;
		NSComparisonResult result = [aType compare:bType];
		if (result != NSOrderedSame)
			return result;
	}
	return [self localizedStandardCompare:other];
}

//#define LOGSORT

static time_t ExifDateFromFile(NSString *s) {
	s = ResolveAliasToPath(s);
	NSString *x = s.pathExtension.lowercaseString;
	const char *c = s.fileSystemRepresentation;
	time_t t;
#ifdef LOGSORT
	static NSMutableSet *seen;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		seen = [NSMutableSet set];
	});
	BOOL w = [seen containsObject:s];
	[seen addObject:s];
#endif
	if (IsRaw(x) &&
		(t = ExifDateFromRawFile(c)) != -1) {
#ifdef LOGSORT
		if (!w) NSLog(@"raw %@:%@", [NSDate dateWithTimeIntervalSince1970:t], s.lastPathComponent);
#endif
		return t;
	}
	if ((IsJPEG(x) || [NSHFSTypeOfFile(s) isEqualToString:@"JPEG"]) &&
		(t = ExifDatetimeForFile(c, JPEG)) != -1) {
#ifdef LOGSORT
		if (!w) NSLog(@"jpg %@:%@", [NSDate dateWithTimeIntervalSince1970:t], s.lastPathComponent);
#endif
		return t;
	}
	if (IsHeif(x) &&
		(t = ExifDatetimeForFile(c, HEIF)) != -1) {
#ifdef LOGSORT
		if (!w) NSLog(@"heic %@:%@", [NSDate dateWithTimeIntervalSince1970:t], s.lastPathComponent);
#endif
		return t;
	}
	struct stat buf;
	t = stat(c, &buf) ? -1 : buf.st_birthtimespec.tv_sec;
#ifdef LOGSORT
		if (!w) NSLog(@"stat %@:%@", [NSDate dateWithTimeIntervalSince1970:t], s.lastPathComponent);
#endif
	return t;
}

- (NSComparisonResult)exifDateCompare:(NSString *)other {
	time_t aTime, bTime;
	if ((aTime = ExifDateFromFile(self)) != -1 &&
		(bTime = ExifDateFromFile(other)) != -1 &&
		aTime != bTime) {
		return aTime < bTime ? NSOrderedAscending : NSOrderedDescending;
	}
	return [self localizedStandardCompare:other];
}

typedef struct {
	u_int32_t length;
	struct timespec c, a;
} __attribute__((aligned(4), packed)) times_buf_t;

- (NSComparisonResult)dateAddedCompare:(NSString *)other {
	struct attrlist attrlist;
	memset(&attrlist, 0, sizeof(attrlist));
	attrlist.bitmapcount = ATTR_BIT_MAP_COUNT;
	attrlist.commonattr = ATTR_CMN_CRTIME|ATTR_CMN_ADDEDTIME;
	times_buf_t aBuf, bBuf;
	if (getattrlist(self.fileSystemRepresentation, &attrlist, &aBuf, sizeof(aBuf), 0) == 0 &&
		getattrlist(other.fileSystemRepresentation, &attrlist, &bBuf, sizeof(bBuf), 0) == 0) {
		time_t aTime = aBuf.a.tv_sec;
		time_t bTime = bBuf.a.tv_sec;
		if (aTime != bTime)
			return aTime < bTime ? NSOrderedAscending : NSOrderedDescending;
		// fall back to creation time
		aTime = aBuf.c.tv_sec;
		bTime = bBuf.c.tv_sec;
		if (aTime != bTime)
			return aTime < bTime ? NSOrderedAscending : NSOrderedDescending;
	}
	return [self localizedStandardCompare:other];
}

@end


static NSToolbarItemIdentifier const DYToolbarToggleBrowserItemID = @"DYToggleFolderBrowser";
static NSToolbarItemIdentifier const DYToolbarSubfoldersItemID = @"DYSubfolders";
static NSToolbarItemIdentifier const DYToolbarViewModeItemID = @"DYViewMode";
static NSToolbarItemIdentifier const DYToolbarSortOrderItemID = @"DYSortOrder";
static NSToolbarItemIdentifier const DYToolbarGroupFilterItemID = @"DYGroupFilter";
static NSToolbarItemIdentifier const DYToolbarShowFilenamesItemID = @"DYShowFilenames";
static NSToolbarItemIdentifier const DYToolbarImageInfoItemID = @"DYImageInfo";
static NSToolbarItemIdentifier const DYToolbarSlideshowItemID = @"DYSlideshow";
static NSToolbarItemIdentifier const DYToolbarSearchItemID = @"DYSearch";

@interface CreeveyMainWindowController () <DYFileWatcherDelegate, NSToolbarDelegate, NSToolbarItemValidation, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate>
@property (nonatomic, readonly) NSSplitView *splitView;
@property BOOL wantsSubfolders;
@property (nonatomic, strong) NSString *recurseRoot;
@property (nonatomic, strong) NSStackView *emptyStateView;
@property (nonatomic, strong) DYSidebarController *sidebarController;
@property (nonatomic, strong) NSPathControl *pathControl;
@property (nonatomic, strong) NSScrollView *listScrollView;
@property (nonatomic, strong) NSTableView *listTableView;
@property (nonatomic, strong) NSSegmentedControl *viewModeControl;
@property (nonatomic, copy) NSString *searchQuery;
@property (nonatomic, strong) NSVisualEffectView *inspectorView;
@property (nonatomic, strong) NSImageView *inspectorPreviewView;
@property (nonatomic, strong) NSTextView *inspectorTextView;
@property (nonatomic, strong) NSButton *inspectorMoreExifCheck;
@property (nonatomic, copy) NSString *currentDirPath;
@end

@implementation CreeveyMainWindowController
{
	NSMutableArray *filenames, *displayedFilenames;
	NSLock *loadImageLock; NSTimeInterval lastThreadTime;
	CreeveyController * __weak appDelegate;
	DirBrowserDelegate * __weak dirBrowserDelegate;
	_Atomic char stopCaching;
	
	NSConditionLock *imageCacheQueueLock;
	NSMutableArray<DYMatrixFileInfo *> *imageCacheQueue, *secondaryImageCacheQueue, *_visibleQueue;
	NSUInteger _lastQueueCount;
	_Atomic BOOL imageCacheQueueRunning;
	_Atomic NSInteger _maxCellWidth;
	BOOL exifWindowNeedsUpdate;
	
	BOOL currentFilesDeletable;
	BOOL filenamesDone, loadingDone, // loadingDone only meaningful if filenamesDone is true, always check both!
	startSlideshowWhenReady;
	NSMutableSet *filesBeingOpened; // to be selected
	short int sortOrder;
	time_t matrixModTime;
	
	short int currCat;
	
	_Atomic BOOL _background;
	BOOL _wantsSubfolders;
	NSImage *_brokenDoc, *_loadingImage;
	NSMutableSet *_accessedFiles;
	NSLock *_accessedLock, *_internalLock;
	_Atomic(NSTimeInterval) _statusTime;
	DYFileWatcher *_fileWatcher;
}
@synthesize dirBrowser, slidesBtn, imgMatrix, statusFld, bottomStatusFld;

- (instancetype)initWithWindowNibName:(NSString *)windowNibName {
	if (self = [super initWithWindowNibName:windowNibName]) {
		filenames = [[NSMutableArray alloc] init];
		displayedFilenames = [[NSMutableArray alloc] init];
		loadImageLock = [[NSLock alloc] init];
		filesBeingOpened = [[NSMutableSet alloc] init];
		sortOrder = 1; // by name
		imageCacheQueueLock = [[NSConditionLock alloc] initWithCondition:0];
		imageCacheQueue = [[NSMutableArray alloc] init];
		secondaryImageCacheQueue = [[NSMutableArray alloc] init];
		_visibleQueue = [[NSMutableArray alloc] initWithCapacity:100];
		imageCacheQueueRunning = YES;
		appDelegate = (CreeveyController *)NSApp.delegate;
		_accessedFiles = [[NSMutableSet alloc] init];
		_accessedLock = [[NSLock alloc] init];
		_internalLock = [[NSLock alloc] init];
		_fileWatcher = [[DYFileWatcher alloc] initWithDelegate:self];
	}
    return self;
}

- (void)windowDidLoad {
	[self.window setFrameUsingName:@"MainWindowLoc"];
	// otherwise it uses the frame in the nib
	
	NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
	NSSplitView *splitView = self.splitView;
	splitView.vertical = YES;
	splitView.dividerStyle = NSSplitViewDividerStyleThin;
	[self setupSidebarMaterial];
	float sidebarWidth = [u objectForKey:@"MainWindowSplitViewSidebarWidth"] ? [u floatForKey:@"MainWindowSplitViewSidebarWidth"] : 240.0f;
	if (sidebarWidth > 0.0) [splitView setPosition:MAX(180.0f, sidebarWidth) ofDividerAtIndex:0];
	else dispatch_async(dispatch_get_main_queue(), ^{
		// apparently the splitview can't be collapsed until after windowDidLoad returns
		[splitView setPosition:0 ofDividerAtIndex:0];
	});
	splitView.delegate = self; // must set delegate after restoring position so the didResize notification doesn't save the height from the nib

	imgMatrix.enclosingScrollView.borderType = NSNoBorder;
	statusFld.textColor = NSColor.secondaryLabelColor;
	statusFld.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
	bottomStatusFld.textColor = NSColor.secondaryLabelColor;
	bottomStatusFld.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
	[self setupPathBar];
	[self setupListView];
	[self setupInspectorPane];
	[self setupModernToolbar];

	// Restore persisted View Mode & Inspector state
	if ([u integerForKey:@"MainWindowViewMode"] == 1) {
		self.viewModeControl.selectedSegment = 1;
		[self viewModeChanged:self.viewModeControl];
	}
	if ([u boolForKey:@"MainWindowInspectorOpen"]) {
		dispatch_async(dispatch_get_main_queue(), ^{
			if (self.inspectorView.hidden) {
				[self toggleInspector:nil];
			}
		});
	}

	[imgMatrix setFrameSize:imgMatrix.superview.frame.size];
	imgMatrix.maxCellWidth = _maxCellWidth = [u integerForKey:@"DYWrappingMatrixMaxCellWidth"];
	imgMatrix.cellWidth = [u floatForKey:@"thumbCellWidth"];
	self.window.restorationClass = [CreeveyController class];
	
	dirBrowserDelegate = dirBrowser.delegate;
	dirBrowserDelegate.revealedDirectories = appDelegate.revealedDirectories;

	NSImage *brokenSymbol = [NSImage imageWithSystemSymbolName:@"exclamationmark.triangle" accessibilityDescription:@"Unreadable Image"];
	if (brokenSymbol) {
		NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:32 weight:NSFontWeightLight];
		NSImage *configured = [brokenSymbol imageWithSymbolConfiguration:cfg];
		_brokenDoc = [NSImage imageWithSize:NSMakeSize(160, 120) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
			[[NSColor.quaternaryLabelColor colorWithAlphaComponent:0.15] setFill];
			[[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(dstRect, 4, 4) xRadius:8 yRadius:8] fill];
			NSSize symSize = configured.size;
			NSRect symRect = NSMakeRect(NSMidX(dstRect) - symSize.width / 2.0,
										NSMidY(dstRect) - symSize.height / 2.0,
										symSize.width,
										symSize.height);
			[configured drawInRect:symRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:0.55];
			return YES;
		}];
	} else {
		_brokenDoc = [NSImage imageNamed:@"brokendoc.tif"];
	}
	NSImage *photoSymbol = [NSImage imageWithSystemSymbolName:@"photo" accessibilityDescription:@"Loading"];
	if (photoSymbol) {
		NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:36 weight:NSFontWeightLight];
		NSImage *configured = [photoSymbol imageWithSymbolConfiguration:cfg];
		_loadingImage = [NSImage imageWithSize:NSMakeSize(160, 120) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
			[[NSColor.quaternaryLabelColor colorWithAlphaComponent:0.15] setFill];
			[[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(dstRect, 4, 4) xRadius:8 yRadius:8] fill];
			NSSize symSize = configured.size;
			NSRect symRect = NSMakeRect(NSMidX(dstRect) - symSize.width / 2.0,
										NSMidY(dstRect) - symSize.height / 2.0,
										symSize.width,
										symSize.height);
			[configured drawInRect:symRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:0.45];
			return YES;
		}];
	} else {
		_loadingImage = [NSImage imageNamed:@"loading.png"];
	}
	imgMatrix.loadingImage = _loadingImage;
	[self setupEmptyStateView];
	NSUInteger workers = 2;
	for (NSUInteger w = 0; w < workers; ++w) {
		[NSThread detachNewThreadSelector:@selector(thumbLoader:) toTarget:self withObject:@(w)];
	}
	[NSUserDefaultsController.sharedUserDefaultsController addObserver:self forKeyPath:@"values.DYWrappingMatrixMaxCellWidth" options:0 context:NULL];
}

- (void)dealloc {
	[NSUserDefaultsController.sharedUserDefaultsController removeObserver:self forKeyPath:@"values.DYWrappingMatrixMaxCellWidth"];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)c context:(void *)context
{
	if ([keyPath isEqualToString:@"values.DYWrappingMatrixMaxCellWidth"]) {
		_maxCellWidth = [NSUserDefaults.standardUserDefaults integerForKey:@"DYWrappingMatrixMaxCellWidth"];
	}
}

- (void)window:(NSWindow *)window willEncodeRestorableState:(NSCoder *)state
{
	BOOL collapsed = statusFld.superview.hidden || statusFld.superview.frame.size.width < 1.0;
	NSString *p = self.path;
	if (!p.length) p = dirBrowserDelegate.unresolvedPath ?: @"";
	NSDictionary *data = @{@"path":p, @"splitWidth":@(collapsed ? 0.0 : statusFld.superview.frame.size.width)};
	[state encodeObject:data forKey:@"creeveyWindowState"];
}

- (void)window:(NSWindow *)window didDecodeRestorableState:(NSCoder *)state
{
	// as of macOS 12, apps must support secure restorable state (apparently malicious attacks could happen if there was bad data masquerading as your saved state)
	// the fix is apparently to give a list of secure classes when you ask to decode the data. See the AppKit release notes for macOS 12.
	NSDictionary *data = [state decodeObjectOfClasses:[NSSet setWithArray:@[[NSDictionary class],[NSString class],[NSNumber class]]] forKey:@"creeveyWindowState"];
	if (![data isKindOfClass:[NSDictionary class]]) data = @{};
	NSString *path = data[@"path"];
	if (![path isKindOfClass:[NSString class]]) path = nil;
	if (path == nil || ![self setPath:path])
		if (![self setPath:[NSUserDefaults.standardUserDefaults stringForKey:@"picturesFolderPath"]])
			[self setPath:NSHomeDirectory()];
	NSNumber *widthObj = data[@"splitWidth"];
	if ([widthObj isKindOfClass:[NSNumber class]]) {
		float width = widthObj.floatValue;
		[self.splitView setPosition:width ofDividerAtIndex:0];
	}
}

- (NSSplitView *)splitView
{
	return self.window.contentView.subviews[0];
}

- (void)windowWillClose:(NSNotification *)notification {
	[self removeAllPathsFromAccessedFilesArray];
	imageCacheQueueRunning = NO;
	[imageCacheQueueLock lock];
	[imageCacheQueueLock unlockWithCondition:1];
}


#pragma mark sorting stuff
- (DYWrappingMatrix *)imageMatrix { return imgMatrix; }
- (short int)sortOrder { return sortOrder; }
- (void)setSortOrder:(short int)n {
	sortOrder = n;
}
- (void)changeSortOrder:(short int)n {
	sortOrder = n;
	[NSThread detachNewThreadSelector:@selector(loadImages:)
							 toTarget:self
						   withObject:nil];
}

- (NSString *)path { return _currentDirPath.length ? _currentDirPath : [dirBrowserDelegate path]; }
- (NSURL *)URL { return [NSURL fileURLWithPath:self.path isDirectory:YES]; }

// returns NO if doesn't exist, useful for applicationDidFinishLaunching
- (BOOL)setPath:(NSString *)s {
	NSFileManager *fm = NSFileManager.defaultManager;
	BOOL isDir;
	NSString *resolvedPath = ResolveAliasToPath(s);
	if (![fm fileExistsAtPath:resolvedPath isDirectory:&isDir])
		return NO;
	if (!isDir) {
		s = s.stringByDeletingLastPathComponent;
		resolvedPath = ResolveAliasToPath(s);
	}
	self.currentDirPath = resolvedPath;
	[dirBrowserDelegate setPath:s];
	[self displayDir:nil];
	[self.window invalidateRestorableState];
	return YES;
}

- (void)setDefaultPath {
	NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
	NSString *s = [u integerForKey:@"startupOption"] == 0
		? [u stringForKey:@"lastFolderPath"]
		: [u stringForKey:@"picturesFolderPath"];
	if (![self setPath:s])
		if (![self setPath:CREEVEY_DEFAULT_PATH])
				[self setPath:NSHomeDirectory()];
	[self.window makeFirstResponder:dirBrowser]; //another stupid workaround, for hiliting
	
}

- (BOOL)pathIsCurrentDirectory:(NSString *)filename {
	NSString *browserPath = self.path;
	if (self.wantsSubfolders) return [filename hasPrefix:[browserPath stringByAppendingString:@"/"]];
	return [filename.stringByDeletingLastPathComponent isEqualToString:browserPath];
}

- (BOOL)pathIsVisibleThreaded:(NSString *)filename {
	NSString *browserPath = dirBrowserDelegate.currentResolvedPath;
	if (self.wantsSubfolders) return [filename hasPrefix:[browserPath stringByAppendingString:@"/"]];
	return [filename.stringByDeletingLastPathComponent isEqualToString:browserPath];
}

- (void)updateDefaults {
	NSUserDefaults *u = NSUserDefaults.standardUserDefaults;
	if ([u integerForKey:@"startupOption"] == 0) {
		NSString *p = self.path;
		if (p.length) [u setObject:p forKey:@"lastFolderPath"];
	}
	[u setFloat:imgMatrix.cellWidth forKey:@"thumbCellWidth"];
	float sidebarWidth = statusFld.superview.hidden ? 0 : statusFld.superview.frame.size.width;
	[u setFloat:sidebarWidth forKey:@"MainWindowSplitViewSidebarWidth"];
	[self.window saveFrameUsingName:@"MainWindowLoc"];
}


- (BOOL)currentFilesDeletable { return currentFilesDeletable; }
- (BOOL)filenamesDone { return filenamesDone; }
- (NSArray *)displayedFilenames { return displayedFilenames; }
- (NSUInteger)indexOfFilename:(NSString *)s {
	return [displayedFilenames indexOfObject:s inSortedRange:NSMakeRange(0, displayedFilenames.count) options:0 usingComparator:self.comparator];
}
typedef NSComparisonResult (*compIMP)(id, SEL, id);
NSComparator ComparatorForSortOrder(short sortOrder) {
	BOOL descending = sortOrder < 0;
	if (descending) sortOrder = -sortOrder;
	SEL sel; switch (sortOrder) {
		case 1: sel = @selector(lastPathComponentCompare:); break;
		case 2: sel = @selector(dateModifiedCompare:); break;
		case 3: sel = @selector(exifDateCompare:); break;
		case 4: sel = @selector(dateAddedCompare:); break;
		case 5: sel = @selector(fileTypeCompare:); break;
		case 6: sel = @selector(fileSizeCompare:); break;
		case 7: sel = @selector(localizedStandardCompare:); break;
		default: sel = @selector(compare:);
	}
	compIMP f = (compIMP)[NSString instanceMethodForSelector:sel];
	if (descending)
		return ^NSComparisonResult(id a, id b) { return f(b, sel, a); };
	return ^NSComparisonResult(id a, id b) { return f(a, sel, b); };
}
- (NSComparator)comparator {
	return ComparatorForSortOrder(sortOrder);
}

- (NSArray *)currentSelection {
	return imgMatrix.selectedFilenames;
}
- (NSIndexSet *)selectedIndexes {
	return imgMatrix.selectedIndexes;
}
- (void)selectIndex:(NSUInteger)i {
	[imgMatrix selectIndex:i];
}

- (void)openFiles:(NSArray *)a withSlideshow:(BOOL)doSlides{
	startSlideshowWhenReady = doSlides;
	[filesBeingOpened addObjectsFromArray:a];
	BOOL isDir;
	NSString *aPath = a[0];
	if ([NSFileManager.defaultManager fileExistsAtPath:aPath isDirectory:&isDir] && !isDir)
		aPath = aPath.stringByDeletingLastPathComponent;
	if ([aPath isEqualToString:self.path]) {
		// special case where the path is the same. Don't reload, just change the selection
		[imgMatrix selectFilenames:a comparator:self.comparator];
		if (doSlides)
			dispatch_async(dispatch_get_main_queue(), ^{
				// need to dispatch this otherwise the slideshow comes up behind this window
				[appDelegate slideshowFromAppOpen:imgMatrix.selectedFilenames];
			});
	} else {
		[self setPath:aPath];
	}
}

#pragma mark FSEvents stuff

- (BOOL)wantsSubfolders {
	[_internalLock lock];
	BOOL result = _wantsSubfolders;
	[_internalLock unlock];
	return result;
}
- (void)setWantsSubfolders:(BOOL)b {
	[_internalLock lock];
	_wantsSubfolders = b;
	_fileWatcher.wantsSubfolders = b;
	[_internalLock unlock];
}

// we handle reasonable real-world scenarios here:
// if the name changes, it will be deleted and added
// if we are sorted by mod time/size and that attribute changes, we need to update the list
// we do *not* handle the case where the EXIF date has changed (why would you ever do this?),
// or where "date added" changes without the user actually moving the file away and back into the folder,
// nor do we handle the user changing a file modification date to *before* the previous value
- (void)watcherFiles:(NSArray *)files deleted:(NSArray *)deleted {
	if (!filenamesDone) return;
	short int sortType = abs(self.sortOrder);
	BOOL sortByModTime = sortType == 2, sortBySize = sortType == 6;
	for (NSString *s in files) {
		NSUInteger count = filenames.count;
		struct stat buf;
		if (sortBySize || (sortByModTime && !stat(s.fileSystemRepresentation, &buf) && buf.st_mtimespec.tv_sec > matrixModTime)) {
			// when sorting by mod time, file list needs to be adjusted if the file's mod time has changed!
			NSUInteger oldIdx, idx = [filenames updateIndexOfObject:s usingComparator:self.comparator oldIndex:&oldIdx];
			if (idx != NSNotFound) {
				if (displayedFilenames.count != filenames.count)
					idx = [displayedFilenames updateIndexOfObject:s usingComparator:self.comparator oldIndex:&oldIdx];
				else
					[displayedFilenames moveObjectAtIndex:oldIdx toIndex:idx];
				if (idx != NSNotFound)
					[imgMatrix moveImageAtIndex:oldIdx toIndex:idx];
				[self fileWasChanged:s];
				continue;
			}
		}
		NSUInteger idx = [filenames indexOfObject:s inSortedRange:NSMakeRange(0, count) options:NSBinarySearchingInsertionIndex usingComparator:self.comparator];
		if (idx < count && [filenames[idx] isEqualToString:s]) {
			[self fileWasChanged:s];
		} else {
			[self addFile:s atIndex:idx];
		}
	}
	for (NSString *s in deleted) {
		NSUInteger idx = (sortOrder == 1 || sortOrder == -1) ? [filenames indexOfObject:s inSortedRange:NSMakeRange(0, filenames.count) options:0 usingComparator:self.comparator] : [filenames indexOfObject:s];
		if (idx != NSNotFound)
			[self fileWasDeleted:s atIndex:idx];
	}
	if (sortByModTime) time(&matrixModTime);
}

- (void)watcherRootChanged:(NSURL *)fileRef {
	if (!filenamesDone) return;
	[self removeAllPathsFromAccessedFilesArray];
	[self clearImageCacheQueue];
	NSString *s = _fileWatcher.path, *newPath = fileRef.path;
	if (newPath == nil) return;
	[self.window setTitleWithRepresentedFilename:newPath];
	[filenames changeBase:s toPath:newPath];
	[displayedFilenames changeBase:s toPath:newPath];
	[imgMatrix changeBase:s toPath:newPath];
}

- (void)addFile:(NSString *)s atIndex:(NSUInteger)idx {
	if (displayedFilenames.count == filenames.count) {
		[displayedFilenames insertObject:s atIndex:idx];
		[imgMatrix addImage:nil withFilename:s atIndex:idx];
	}
	[filenames insertObject:s atIndex:idx];
	[self updateStatusFld];
}

- (void)fileWasChanged:(NSString *)s {
	if (![self pathIsCurrentDirectory:s]) return;
	// update thumb
	DYImageCache *thumbsCache = appDelegate.thumbsCache;
	NSString *theFile = ResolveAliasToPath(s);

	[_accessedLock lock];
	if ([_accessedFiles containsObject:s]) {
		[_accessedFiles removeObject:s];
		[thumbsCache endAccess:theFile];
	}
	[_accessedLock unlock];

	BOOL addedToCache = NO;
	NSImage *thumb = [thumbsCache imageForKeyInvalidatingCacheIfNecessary:theFile];
	if (thumb) {
		[thumbsCache beginAccess:theFile];
		addedToCache = YES;
	} else {
		addedToCache = [thumbsCache cacheFile:theFile fullSize:NO];
		thumb = [thumbsCache imageForKey:theFile];
		if (thumb && !addedToCache) {
			[thumbsCache beginAccess:theFile];
			addedToCache = YES;
		}
	}
	if (!thumb) thumb = _brokenDoc;
	// since we already checked if the file is in the current directory, we can assume the matrix's files have the same sort order
	NSUInteger mtrxIdx = [imgMatrix.filenames indexOfObject:s inSortedRange:NSMakeRange(0, imgMatrix.filenames.count) options:0 usingComparator:self.comparator];
	if (mtrxIdx != NSNotFound) {
		[imgMatrix updateImage:thumb atIndex:mtrxIdx];
		if (addedToCache) {
			[_accessedLock lock];
			[_accessedFiles addObject:s];
			[_accessedLock unlock];
		}
	} else if (addedToCache) {
		[thumbsCache endAccess:theFile];
	}
}
	
- (void)fileWasDeleted:(NSString *)s {
	[self fileWasDeleted:s atIndex:NSNotFound];
}
- (void)fileWasDeleted:(NSString *)s atIndex:(NSUInteger)i {
	if (![self pathIsCurrentDirectory:s]) return;
	BOOL linearSearch = abs(self.sortOrder) != 1;
	NSUInteger mtrxIdx;
	if (i == NSNotFound) {
		i = linearSearch ? [filenames indexOfObject:s] : [filenames indexOfObject:s inSortedRange:NSMakeRange(0, filenames.count) options:0 usingComparator:self.comparator];
	}
	if (i != NSNotFound) {
		stopCaching = 1;
		[loadImageLock lock];
		if ((mtrxIdx = linearSearch ? [imgMatrix.filenames indexOfObject:s] : [imgMatrix.filenames indexOfObject:s inSortedRange:NSMakeRange(0, imgMatrix.filenames.count) options:0 usingComparator:self.comparator]) != NSNotFound) {
			[imgMatrix removeImageAtIndex:mtrxIdx];
			[displayedFilenames removeObjectAtIndex:mtrxIdx];
		}
		[filenames removeObjectAtIndex:i];
		[loadImageLock unlock];

		[_accessedLock lock];
		if ([_accessedFiles containsObject:s]) {
			[_accessedFiles removeObject:s];
			[appDelegate.thumbsCache endAccess:ResolveAliasToPath(s)];
		}
		[_accessedLock unlock];

		if (!filenamesDone || !loadingDone) //[imgMatrix numCells] < [filenames count])
			[NSThread detachNewThreadSelector:@selector(loadImages:)
									 toTarget:self
								   withObject:filenamesDone ? [dirBrowserDelegate path] : nil];
		// must check filenamesDone in case interrupted
		[self updateStatusFld];
		if (imgMatrix.numCells == 0)
			slidesBtn.enabled = NO; // **
	}
}

- (void)filesWereUndeleted:(NSArray *)a {
	NSString *currentPath = self.path;
	BOOL subfolders = self.wantsSubfolders;
	for (NSString *s in a) {
		if (subfolders ? [s hasPrefix:currentPath] : [s.stringByDeletingLastPathComponent isEqualToString:currentPath])
			dispatch_async(dispatch_get_main_queue(), ^{
				if (!filenamesDone) return;
				NSUInteger count = filenames.count;
				NSUInteger idx = [filenames indexOfObject:s inSortedRange:NSMakeRange(0, count) options:NSBinarySearchingInsertionIndex usingComparator:self.comparator];
				if (idx == count || ![filenames[idx] isEqualToString:s])
					[self addFile:s atIndex:idx];
			});
	}
}

- (void)updateStatusFld {
	id s = NSLocalizedString(@"%u images", @"");
	NSString *status = currCat
		? [NSString stringWithFormat:@"%@: %@",
			[NSString stringWithFormat:NSLocalizedString(@"Group %i", @""), currCat],
			[NSString stringWithFormat:s, displayedFilenames.count]]
		: [NSString stringWithFormat:s, filenames.count];
	[self updateStatusString:status];
	[self updateEmptyState];
	if (self.listTableView && !self.listScrollView.hidden) {
		[self.listTableView reloadData];
	}
}

- (void)updateStatusString:(NSString *)s {
	_statusTime = NSDate.timeIntervalSinceReferenceDate;
	statusFld.stringValue = s;
}

- (void)updateStatusOnMainThread:(NSString * (^)(void))f {
	NSTimeInterval timeStamp = _statusTime = NSDate.timeIntervalSinceReferenceDate;
	dispatch_async(dispatch_get_main_queue(), ^{
		if (_statusTime > timeStamp) return;
		NSString *s = f();
		if (s) statusFld.stringValue = s;
	});
}

- (void)clearImageCacheQueue {
	[imageCacheQueueLock lock];
	[imageCacheQueue removeAllObjects];
	[secondaryImageCacheQueue removeAllObjects];
	[imageCacheQueueLock unlockWithCondition:0];
}

- (void)removeAllPathsFromAccessedFilesArray {
	DYImageCache *thumbsCache = appDelegate.thumbsCache;
	[_accessedLock lock];
	for (NSString *s in _accessedFiles) {
		[thumbsCache endAccess:ResolveAliasToPath(s)];
	}
	[_accessedFiles removeAllObjects];
	[_accessedLock unlock];
}

#pragma mark load thread
- (void)loadImages:(NSString *)thePath { // called in a separate thread
										 //NSLog(@"loadImages thread started for %@", thePath);
	// assume (incorrectly?) that threads will be executed in the order detached
	// better to set in loadDir and pass it in?
	NSTimeInterval myThreadTime;
	@autoreleasepool {
		myThreadTime = lastThreadTime = NSDate.timeIntervalSinceReferenceDate;
		// setting stopCaching stops only one thread (see below)
		// if there's a backlog of several threads, need to check thread time instead
		[loadImageLock lock];
		if (myThreadTime < lastThreadTime) {
			//NSLog(@"stale thread aborted, %@", thePath);
			[loadImageLock unlock];
			return;
		}
		stopCaching = 0;
		NSThread.currentThread.name = [NSString stringWithFormat:@"loadImages:%@", thePath.lastPathComponent];

		NSUInteger i = 0;
		NSString *loadingMsg = NSLocalizedString(@"Getting filenames...", @"");
		//NSTimeInterval imgloadstarttime = NSDate.timeIntervalSinceReferenceDate;
	
		dispatch_async(dispatch_get_main_queue(), ^{
			[imgMatrix removeAllImages];
		});
		NSMutableSet *filesForSlideshow = startSlideshowWhenReady ? [NSMutableSet setWithCapacity:filesBeingOpened.count] : nil;
		if (thePath) {
			dispatch_async(dispatch_get_main_queue(), ^{
				[_fileWatcher stop];
			});
			[filenames removeAllObjects];
			[self clearImageCacheQueue];
			BOOL recurseSubfolders = self.wantsSubfolders;
			NSDirectoryEnumerator *e = CreeveyEnumerator(thePath, recurseSubfolders);
			for (NSURL *url in e) {
				@autoreleasepool {
					if ([appDelegate handledDirectory:url subfolders:recurseSubfolders e:e])
						continue;
					if ([appDelegate shouldShowFile:url]) {
						NSString *aPath = url.path;
						[filenames addObject:aPath];
						if (startSlideshowWhenReady && [filesBeingOpened containsObject:aPath])
							[filesForSlideshow addObject:aPath];
						if ((++i & 127) == 0)
							[self updateStatusOnMainThread:^NSString *{
								return [NSString stringWithFormat:@"%@ (%lu)", loadingMsg, i];
							}];
					}
					if (stopCaching) {
						[filenames removeAllObjects]; // so it fails count > 0 test below
						break;
					}
				}
			}
		}
		if (filenames.count) {
			[self updateStatusOnMainThread:^NSString *{
				return [NSString stringWithFormat:NSLocalizedString(@"Sorting %lu filenames…", @""), filenames.count];
			}];
			if (abs(sortOrder) == 3) {
				// Pre-compute EXIF dates once in O(N) instead of O(N log N) disk reads during sort
				NSMutableDictionary<NSString *, NSNumber *> *exifDates = [NSMutableDictionary dictionaryWithCapacity:filenames.count];
				for (NSString *path in filenames) {
					exifDates[path] = @(ExifDateFromFile(path));
				}
				BOOL descending = sortOrder < 0;
				[filenames sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
					time_t ta = exifDates[a].longValue;
					time_t tb = exifDates[b].longValue;
					NSComparisonResult res;
					if (ta != -1 && tb != -1 && ta != tb) {
						res = ta < tb ? NSOrderedAscending : NSOrderedDescending;
					} else {
						res = [a localizedStandardCompare:b];
					}
					return descending ? -res : res;
				}];
			} else {
				[filenames sortUsingComparator:self.comparator];
			}
		}
		if (currCat) { // currCat > 0 whenever cat changes (see keydown)
			// this means deleting when a cat is displayed will cause unsightly flashing
			// but we can live with that for now. maybe temp set currcat to 0?
			[self clearImageCacheQueue];
			[displayedFilenames removeAllObjects];
			if (currCat == 1) {
				currCat = 0;
				[displayedFilenames addObjectsFromArray:filenames];
			} else {
				for (NSString *path in filenames) {
					if ([appDelegate.cats[currCat-2] containsObject:path])
						[displayedFilenames addObject:path];
				}
			}
		} else {
			[displayedFilenames setArray:filenames];
		}
		time(&matrixModTime);
		if (!stopCaching && myThreadTime >= lastThreadTime && startSlideshowWhenReady) {
			startSlideshowWhenReady = NO;
			// set this back to NO so we don't get infinite slideshow looping if a category is selected (initiated by windowDidBecomeMain:)
			if (filesForSlideshow.count) {
				NSArray *files = [filesForSlideshow.allObjects sortedArrayUsingComparator:self.comparator];
				[appDelegate performSelectorOnMainThread:@selector(slideshowFromAppOpen:) withObject:files waitUntilDone:NO]; // this must be called after displayedFilenames is sorted in case it calls back for indexOfFilename:
			}
		}
		filenamesDone = YES;
		//NSLog(@"got %d files.", [filenames count]);
	}
#pragma mark populate matrix
	@autoreleasepool {
		DYImageCache *thumbsCache = appDelegate.thumbsCache;
		[self removeAllPathsFromAccessedFilesArray];

		NSUInteger i = 0;
		NSMutableIndexSet *selectedIndexes = [NSMutableIndexSet indexSet];
		if (displayedFilenames.count > 0) {
			loadingDone = NO;
			dispatch_async(dispatch_get_main_queue(), ^{
				slidesBtn.enabled = YES;
			});
			currentFilesDeletable = [NSFileManager.defaultManager isDeletableFileAtPath:displayedFilenames[0]];
		
			NSUInteger numFiles = displayedFilenames.count;
			NSUInteger maxThumbs = [NSUserDefaults.standardUserDefaults
									integerForKey:@"maxThumbsToLoad"];
		
			for (; i<numFiles; ++i) {
				if (stopCaching) {
					//NSLog(@"aborted1 %@", origPath);
					break;
				}
				NSString *origPath = displayedFilenames[i];
				NSString *resolvedPath = ResolveAliasToPath(origPath);
				NSImage *cachedImage = [thumbsCache imageForKeyInvalidatingCacheIfNecessary:resolvedPath];
				// what happens if another window happens to invalidate a thumb that we started "access" to?
				// Actually it won't matter if we make too many calls to endAccess:, worst case is we'll have to recache it at some point.
				dispatch_async(dispatch_get_main_queue(), ^{
					[imgMatrix addImage:cachedImage withFilename:origPath];
				});
				if (cachedImage != nil) {
					[thumbsCache beginAccess:resolvedPath];
					[_accessedLock lock];
					[_accessedFiles addObject:origPath];
					[_accessedLock unlock];
				}
				if ([filesBeingOpened containsObject:origPath])
					[selectedIndexes addIndex:i];

				// now, to simulate the original behavior, add a certain number of
				// images to the queue automatically
				if (cachedImage == nil && i < maxThumbs) {
					[imageCacheQueueLock lock];
					[secondaryImageCacheQueue addObject:[[DYMatrixFileInfo alloc] initWithPath:origPath index:i]];
					[imageCacheQueueLock unlockWithCondition:1];
				}
			}
		}
		loadingDone = (i==displayedFilenames.count);
		/*if (i) {
		 NSTimeInterval delta = NSDate.timeIntervalSinceReferenceDate - imgloadstarttime;
		 NSLog(@"%d files/%f secs = %f/s; %f s/file", i, delta,
		 i / delta, delta/i);
		 }*/
		if (myThreadTime == lastThreadTime) {
			[self performSelectorOnMainThread:@selector(updateStatusFld) withObject:nil waitUntilDone:NO];
			if (thePath)
				dispatch_async(dispatch_get_main_queue(), ^{
					[_fileWatcher watchDirectory:thePath];
				});
		}
		if (loadingDone && filesBeingOpened.count) {
			[filesBeingOpened removeAllObjects];
			if (myThreadTime == lastThreadTime && selectedIndexes.count)
				dispatch_async(dispatch_get_main_queue(), ^{
					if ([thePath isEqualToString:dirBrowserDelegate.currentResolvedPath])
						[imgMatrix scrollToFirstSelected:selectedIndexes];
				});
		}
		[loadImageLock unlock];
	}
}

- (IBAction)displayDir:(id)sender {
	stopCaching = 1;
	currentFilesDeletable = NO;
	filenamesDone = NO;
	currCat = 0;
	slidesBtn.enabled = NO;
	NSString *currentPath = _currentDirPath.length ? _currentDirPath : [dirBrowserDelegate path];
	_subfoldersButton.enabled = ![currentPath isEqualToString:@"/"]; // let's not ever load up the entire file system
	if (self.wantsSubfolders && sender) { // sender is dirBrowserDelegate when non-nil
		if (![currentPath hasPrefix:_recurseRoot]) {
			self.wantsSubfolders = NO;
			_subfoldersButton.state = NSControlStateValueOff;
		}
	}
	if (self.searchQuery.length) {
		self.searchQuery = @"";
		for (NSToolbarItem *ti in self.window.toolbar.items) {
			if ([ti isKindOfClass:[NSSearchToolbarItem class]]) {
				((NSSearchToolbarItem *)ti).searchField.stringValue = @"";
			}
		}
	}
	[self updateStatusString:NSLocalizedString(@"Getting filenames...", @"")];
	[self.window setTitleWithRepresentedFilename:currentPath];
	self.pathControl.URL = [NSURL fileURLWithPath:currentPath isDirectory:YES];
	[self.sidebarController selectPath:currentPath];
	[NSThread detachNewThreadSelector:@selector(loadImages:)
							 toTarget:self withObject:currentPath];
}

- (IBAction)setRecurseSubfolders:(id)sender {
	NSButton *button = sender;
	self.wantsSubfolders = (button.state == NSControlStateValueOn);
	// remember where we started recursing subfolders
	if (self.wantsSubfolders) {
		NSString *path = [dirBrowserDelegate path];
		// but don't reset if we're still in a subfolder from the last time this was set
		if (_recurseRoot == nil || ![path hasPrefix:_recurseRoot])
			// add a slash so we continue recursing for any sibling folders, but not the parent folder
			self.recurseRoot = [[dirBrowserDelegate path].stringByDeletingLastPathComponent stringByAppendingString:@"/"];
	} else {
		// if user aborted, assume that's not a good place to recurse
		if (!filenamesDone)
			self.recurseRoot = nil;
	}
	[self displayDir:nil];
}


#pragma mark menu stuff
- (void)selectAll:(id)sender{
	[self.window makeFirstResponder:imgMatrix];
	[imgMatrix selectAll:sender];
}

- (void)selectNone:(id)sender{
	[imgMatrix selectNone:sender];
}


#pragma mark event stuff
- (void)fakeKeyDown:(NSEvent *)e {
	[self.window makeFirstResponder:imgMatrix];
	[imgMatrix keyDown:e];
	[self.window makeFirstResponder:dirBrowser];
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
	if (event.type == NSEventTypeKeyDown) {
		NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
		if (mods == (NSEventModifierFlagOption | NSEventModifierFlagCommand) && [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"f"]) {
			for (NSToolbarItem *ti in self.window.toolbar.items) {
				if ([ti isKindOfClass:[NSSearchToolbarItem class]]) {
					[self.window makeFirstResponder:((NSSearchToolbarItem *)ti).searchField];
					return YES;
				}
			}
		}
	}
	return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)e {
	if (e.characters.length == 0) return;
	unichar c = [e.characters characterAtIndex:0];
	if (c == ' ' && (e.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask) == 0) {
		if (imgMatrix.selectedIndexes.count > 0) {
			[self toggleQuickLookPanel:nil];
			return;
		}
	}
	if ((c == '\r' || c == 3) && !self.listScrollView.hidden && self.window.firstResponder == self.listTableView) {
		if (imgMatrix.selectedIndexes.count > 0) {
			[NSApp sendAction:@selector(openSelectedFiles:) to:nil from:nil];
			return;
		}
	}
	if (filenamesDone && c >= NSF1FunctionKey && c <= NSF12FunctionKey) {
		c = c - NSF1FunctionKey + 1;
		if ((e.modifierFlags & NSEventModifierFlagCommand) != 0) {
			NSUInteger i;
			short j;
			NSArray *a = imgMatrix.selectedFilenames;
			if (!a.count) {
				NSBeep();
				return;
			}
			
			NSMutableSet * __strong *cats = appDelegate.cats;
			for (i=a.count-1; i != -1; i--) { // TODO: this code is suspect
				id fname = a[i];
				if (c == 1) {
					for (j=0; j<NUM_FNKEY_CATS; ++j)
						[cats[j] removeObject:fname];
				} else {
					if ([cats[c-2] containsObject:fname])
						[cats[c-2] removeObject:fname];
					else
						[cats[c-2] addObject:fname];
				}
			}
			[appDelegate updateCats];
			if (!currCat || (c && c != currCat)) {
				[self updateStatusString:[NSString stringWithFormat:
					NSLocalizedString(@"%u image(s) updated for Group %i", @""),
					(unsigned int)a.count, c]];
				[self performSelector:@selector(updateStatusFld)
						   withObject:nil
						   afterDelay:2];
				return;
			} // but reload, below, if displaying a cat
		} else {
			if (c==1) c = 0;
			if (currCat == c) return;
			currCat = c ? c : 1; // strictly speaking, should go after the lock
			// but we're reloading anyway, it's OK
		}
		
		stopCaching = 1; // don't need to lock, not changing anything
		currentFilesDeletable = NO; // dup code from displayDir?
		filenamesDone = NO;
		slidesBtn.enabled = NO;
		[NSThread detachNewThreadSelector:@selector(loadImages:)
								 toTarget:self
							   withObject:nil];
		return;
	}
	[super keyDown:e];
}


#pragma mark window delegate methods
- (void)windowDidResignMain:(NSNotification *)aNotification {
	_background = YES;
}

- (void)windowDidBecomeMain:(NSNotification *)aNotification {
	[self updateExifInfo];
	_background = NO;
	if (filenamesDone && currCat) { // reload in case category membership of certain files changed;
		// ** we should probably notify when cats change instead
		// ** and also handle the case where you change something's category so it no longer belongs in the current view
		stopCaching = 1;
		[loadImageLock lock];
		// make reloading less bad by saving selection
		[filesBeingOpened addObjectsFromArray:imgMatrix.selectedFilenames];
		[loadImageLock unlock];
		[NSThread detachNewThreadSelector:@selector(loadImages:)
								 toTarget:self
							   withObject:nil];
	}
}

// the existence of this method enables the '+' button in the tab bar
- (void)newWindowForTab:(id)sender {
	[appDelegate newTab:self];
}

- (void)updateExifInfo:(id)sender {
	[self updateDockedInspector];
	NSTextView *exifTextView = appDelegate.exifTextView;
	if (!exifTextView.window.visible) return;
	NSView *mainView = exifTextView.window.contentView;
	NSImageView *thumbView = [mainView viewWithTag:2];
	NSMutableAttributedString *attStr;
	NSMutableIndexSet *selectedIndexes = imgMatrix.selectedIndexes;
	if (selectedIndexes.count == 1) {
		DYImageCache *cache = appDelegate.thumbsCache;
		NSString *path = imgMatrix.firstSelectedFilename;
		NSButton *moreBtn = [mainView viewWithTag:1];
		attStr = Fileinfo2EXIFString(path, cache, moreBtn.state);
		NSString *resolvedPath = ResolveAliasToPath(path);
		exifWindowNeedsUpdate = [cache infoForKey:resolvedPath] == nil;
		if (!exifWindowNeedsUpdate)
			thumbView.image = [DYExiftags exifThumbForPath:resolvedPath];
	} else {
		id s = selectedIndexes.count
		? [NSString stringWithFormat:NSLocalizedString(@"%d images selected.", @""),
		   (unsigned int)selectedIndexes.count]
		: NSLocalizedString(@"No images selected.", @"");
		attStr = [[NSMutableAttributedString alloc] initWithString:s attributes:@{NSFontAttributeName:[NSFont userFontOfSize:12]}];
		thumbView.image = nil;
		exifWindowNeedsUpdate = NO;
	}
	[attStr addAttribute:NSForegroundColorAttributeName value:NSColor.labelColor range:NSMakeRange(0,attStr.length)];
	[exifTextView.textStorage setAttributedString:attStr];
}

- (void)updateExifInfo {
	[self updateExifInfo:nil];
}

#pragma mark splitview delegate

- (void)splitViewDidResizeSubviews:(NSNotification *)notification
{
	float sidebarWidth = statusFld.superview.hidden ? 0 : statusFld.superview.frame.size.width;
	[NSUserDefaults.standardUserDefaults setFloat:sidebarWidth forKey:@"MainWindowSplitViewSidebarWidth"];
}

- (CGFloat)splitView:(NSSplitView *)splitView constrainMinCoordinate:(CGFloat)proposedMinimumPosition ofSubviewAt:(NSInteger)dividerIndex {
	if (dividerIndex == 0) return 180.0;
	return MAX(360.0, splitView.bounds.size.width - 420.0);
}

- (CGFloat)splitView:(NSSplitView *)splitView constrainMaxCoordinate:(CGFloat)proposedMaximumPosition ofSubviewAt:(NSInteger)dividerIndex {
	if (dividerIndex == 0) return MIN(480.0, splitView.bounds.size.width - 260.0);
	return splitView.bounds.size.width - 220.0;
}

-(BOOL)splitView:(NSSplitView *)splitView canCollapseSubview:(NSView *)subview {
	return subview == dirBrowser.superview || subview == self.inspectorView;
}

#pragma mark wrapping matrix methods
- (void)wrappingMatrixSelectionDidChange:(NSIndexSet *)selectedIndexes {
	NSString *s;
	NSUInteger count = selectedIndexes.count;
	if (count == 0) {
		s = @"";
	} else {
		DYImageInfo *info;
		DYImageCache *thumbsCache = appDelegate.thumbsCache;
		if (count == 1) {
			NSString *path = imgMatrix.firstSelectedFilename;
			NSString *theFile = ResolveAliasToPath(path);
			info = [thumbsCache infoForKey:theFile];
			NSSize pixelSize;
			off_t fileSize;
			if (info) {
				pixelSize = info->pixelSize;
				fileSize = info->fileSize;
			} else {
				struct stat buf;
				if (!stat(theFile.fileSystemRepresentation, &buf))
					fileSize = buf.st_size;
				else
					fileSize = 0;
				if (IsNotCGImage(theFile.pathExtension.lowercaseString)) {
					NSImage *img = [[NSImage alloc] initByReferencingFile:theFile];
					pixelSize = img ? img.size : NSZeroSize;
				} else {
					CGImageSourceRef imgSrc = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:theFile isDirectory:NO], NULL);
					if (imgSrc) {
						NSDictionary *opts = @{(__bridge NSString *)kCGImageSourceShouldCache: @NO};
						CGImageRef ref = CGImageSourceCreateImageAtIndex(imgSrc, 0, (__bridge CFDictionaryRef)opts);
						if (ref) {
							pixelSize.width = CGImageGetWidth(ref);
							pixelSize.height = CGImageGetHeight(ref);
							CFRelease(ref);
						} else
							pixelSize = NSZeroSize;
						CFRelease(imgSrc);
					} else
						pixelSize = NSZeroSize;
				}
			}
			NSUInteger idx = [dirBrowserDelegate path].length+1;
			NSString *fileName = idx > path.length ? path : [path substringFromIndex:idx];
			s = [fileName stringByAppendingFormat:@" %dx%d (%@)",
				 (int)pixelSize.width, (int)pixelSize.height, FileSize2String(fileSize)];
		} else {
			unsigned long long totalSize = 0;
			for (NSString *path in imgMatrix.selectedFilenames) {
				NSString *theFile = ResolveAliasToPath(path);
				info = [thumbsCache infoForKey:theFile];
				if (info)
					totalSize += info->fileSize;
				else {
					struct stat buf;
					if (!stat(theFile.fileSystemRepresentation, &buf))
						totalSize += buf.st_size;
				}
			}
			s = [NSString stringWithFormat:@"%@ (%@)",
				 [NSString stringWithFormat:NSLocalizedString(@"%d images selected.", @""), (unsigned int)selectedIndexes.count],
				 FileSize2String(totalSize)];
		}
	}
	bottomStatusFld.stringValue = s;
	if (self.listTableView && !self.listScrollView.hidden) {
		[self.listTableView selectRowIndexes:selectedIndexes byExtendingSelection:NO];
	}
	if (QLPreviewPanel.sharedPreviewPanelExists && QLPreviewPanel.sharedPreviewPanel.visible) {
		[QLPreviewPanel.sharedPreviewPanel reloadData];
	}
	[self updateExifInfo];
}

- (NSImage *)wrappingMatrixWantsImageForFile:(NSString *)filename atIndex:(NSUInteger)i {
	DYImageCache *thumbsCache = appDelegate.thumbsCache;
	NSImage *thumb = [thumbsCache imageForKeyInvalidatingCacheIfNecessary:ResolveAliasToPath(filename)];
	if (thumb) return thumb;
	[imageCacheQueueLock lock];
	[imageCacheQueue insertObject:[[DYMatrixFileInfo alloc] initWithPath:filename index:i] atIndex:0];
	[imageCacheQueueLock unlockWithCondition:1];
	return nil;
}

// this thread runs forever, waiting for objects to be added to its queue
- (void)thumbLoader:(id)arg { @autoreleasepool {
	NSThread.currentThread.name = [NSString stringWithFormat:@"thumbLoader:%@", arg ?: @0];
	NSThread.currentThread.qualityOfService = NSQualityOfServiceDefault;
	DYImageCache *thumbsCache = appDelegate.thumbsCache;
	NSUInteger i, itemsSinceStateSync = 0;
	NSTimeInterval lastStatusUpdate = 0;
	NSString *loadingMsg = NSLocalizedString(@"Loading %lu of %lu...", @"");
	BOOL workToDo = YES;
	DYMatrixState *currState = [[DYMatrixState alloc] init];
	while (YES) {
		@autoreleasepool {
			// Refresh visible rect state periodically rather than blocking on main thread for every single item
			if (itemsSinceStateSync == 0 || itemsSinceStateSync >= 8) {
				dispatch_sync(dispatch_get_main_queue(), ^{
					[imgMatrix loadCurrentState:currState];
				});
				itemsSinceStateSync = 0;
			}
			++itemsSinceStateSync;
			[imageCacheQueueLock lockWhenCondition:1];
			if (!imageCacheQueueRunning) {
				// wake any remaining worker threads before terminating
				[imageCacheQueueLock unlockWithCondition:1];
				break;
			}
			// use secondary queue if primary queue is empty
			// note: the secondary queue may be empty if all items are in the visibleQueue
			if (imageCacheQueue.count == 0 && secondaryImageCacheQueue.count) {
				[imageCacheQueue addObject:secondaryImageCacheQueue[0]];
				[secondaryImageCacheQueue removeObjectAtIndex:0];
			}
			if (imageCacheQueue.count == 0 && _visibleQueue.count == 0) {
				[imageCacheQueueLock unlockWithCondition:0];
				continue;
			}
			DYMatrixFileInfo *d;
			// discard any items in the queue that are no longer in the browser's directory.
			// prioritize important files (the visible ones) by putting them in a higher-priority array.
			if (!_visibleQueue.count                   // nothing in the priority queue, so search for more items to add to it...
				&& imageCacheQueue.count != _lastQueueCount // but skip this if nothing has been added to the queue
				)
			{
				i = imageCacheQueue.count;
				while (i--) {
					d = imageCacheQueue[i];
					if (![self pathIsVisibleThreaded:d->path]) {
						if (imageCacheQueue.count > 1)
							[imageCacheQueue removeObjectAtIndex:i];
						continue;
					}
					if ([currState imageWithFileInfoNeedsDisplay:d]) {
						[_visibleQueue addObject:d];
						[imageCacheQueue removeObjectAtIndex:i];
					}
				}
			}
			_lastQueueCount = imageCacheQueue.count;
			// skip any files that are not visible in the matrix view.
			i = 0;
			while (YES) {
				if (_visibleQueue.count) {
					// run through this "pre-approved" array before touching the main queue
					d = _visibleQueue[0];
					if ([currState imageWithFileInfoNeedsDisplay:d] || _visibleQueue.count == 1) {
						[_visibleQueue removeObjectAtIndex:0];
						break;
					} else {
						// if the cell is no longer visible, invalidate the visibleQueue
						[imageCacheQueue addObjectsFromArray:_visibleQueue];
						[_visibleQueue removeAllObjects];
						continue;
					}
				}
				d = imageCacheQueue[i];
				if (imageCacheQueue.count-1 == i) { // if we've reached the last item of the array, we have to process it
					[imageCacheQueue removeObjectAtIndex:i];
					break;
				}
				if ([currState imageWithFileInfoNeedsDisplay:d]) {
					[imageCacheQueue removeObjectAtIndex:i];
					break;
				}
				++i;
			}
			workToDo = (imageCacheQueue.count || _visibleQueue.count || secondaryImageCacheQueue.count);
			[imageCacheQueueLock unlockWithCondition:workToDo ? 1 : 0]; // keep the condition as 1 (more work needs to be done) if there's still stuff in the array
			
			NSString *origPath = d->path, *theFile = ResolveAliasToPath(origPath);
			NSImage *thumb = [appDelegate.thumbsCache imageForKey:theFile];
			BOOL addedToCache = NO;
			if (thumb) {
				[thumbsCache beginAccess:theFile];
				addedToCache = YES;
			} else {
				NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
				if (now - lastStatusUpdate > 0.15) {
					lastStatusUpdate = now;
					[self updateStatusOnMainThread:^NSString *{
						if (imgMatrix.numCells == 0) return nil;
						[_accessedLock lock];
						NSUInteger k = _accessedFiles.count;
						[_accessedLock unlock];
						return [NSString stringWithFormat:loadingMsg, k+1, imgMatrix.numCells];
					}];
				}
				addedToCache = [thumbsCache cacheFile:theFile fullSize:NO]; // will sleep if pending
				thumb = [thumbsCache imageForKey:theFile];
				if (thumb && !addedToCache) {
					// someone beat us to it
					[thumbsCache beginAccess:theFile];
					addedToCache = YES;
				}
			}
			
			if (!thumb)
				thumb = _brokenDoc;
			dispatch_async(dispatch_get_main_queue(), ^{
				if ([imgMatrix setImage:thumb atIndex:d->idx forFilename:origPath]) {
					if (self.listTableView && !self.listScrollView.hidden) {
						[self.listTableView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:d->idx]
													  columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, self.listTableView.numberOfColumns)]];
					}
					if (addedToCache) {
						[_accessedLock lock];
						[_accessedFiles addObject:origPath];
						[_accessedLock unlock];
						if (exifWindowNeedsUpdate && self.window.isMainWindow && [imgMatrix.firstSelectedFilename isEqualToString:origPath]) {
							[self updateExifInfo];
						}
					}
				} else if (addedToCache) {
					[thumbsCache endAccess:theFile];
				}
			});
			if (_background)
				[NSThread sleepForTimeInterval:0.1];
		}
		if (!workToDo)
			[self performSelectorOnMainThread:@selector(updateStatusFld)
								   withObject:nil
								waitUntilDone:NO];
	}
}}

#pragma mark - Empty State & Modern Toolbar

- (void)setupEmptyStateView {
	NSScrollView *scrollView = imgMatrix.enclosingScrollView;
	NSView *container = scrollView.superview;
	if (!container) return;

	NSBox *separator = [[NSBox alloc] initWithFrame:NSZeroRect];
	separator.boxType = NSBoxSeparator;
	separator.translatesAutoresizingMaskIntoConstraints = NO;
	[container addSubview:separator];

	NSImageView *iconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
	NSImage *symbol = [NSImage imageWithSystemSymbolName:@"photo.on.rectangle.angled" accessibilityDescription:nil];
	if (symbol) {
		NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:36 weight:NSFontWeightLight];
		iconView.image = [symbol imageWithSymbolConfiguration:cfg];
		iconView.contentTintColor = NSColor.tertiaryLabelColor;
	}

	NSTextField *titleLabel = [NSTextField labelWithString:NSLocalizedString(@"No Images", @"empty state title")];
	titleLabel.font = [NSFont systemFontOfSize:14 weight:NSFontWeightMedium];
	titleLabel.textColor = NSColor.secondaryLabelColor;

	NSStackView *stack = [NSStackView stackViewWithViews:@[iconView, titleLabel]];
	stack.orientation = NSUserInterfaceLayoutOrientationVertical;
	stack.alignment = NSLayoutAttributeCenterX;
	stack.spacing = 8.0;
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	stack.hidden = YES;
	[container addSubview:stack];
	self.emptyStateView = stack;

	[NSLayoutConstraint activateConstraints:@[
		[separator.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
		[separator.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
		[separator.topAnchor constraintEqualToAnchor:scrollView.bottomAnchor],
		[stack.centerXAnchor constraintEqualToAnchor:scrollView.centerXAnchor],
		[stack.centerYAnchor constraintEqualToAnchor:scrollView.centerYAnchor],
	]];
}

- (void)updateEmptyState {
	if (!self.emptyStateView) return;
	self.emptyStateView.hidden = !(filenamesDone && displayedFilenames.count == 0);
}

- (void)setupSidebarMaterial {
	NSView *sidebar = dirBrowser.superview;
	if (!sidebar) return;
	NSVisualEffectView *vev = [[NSVisualEffectView alloc] initWithFrame:sidebar.bounds];
	vev.material = NSVisualEffectMaterialSidebar;
	vev.blendingMode = NSVisualEffectBlendingModeBehindWindow;
	vev.state = NSVisualEffectStateFollowsWindowActiveState;
	vev.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	[sidebar addSubview:vev positioned:NSWindowBelow relativeTo:nil];
	dirBrowser.hidden = YES;

	DYSidebarController *sc = [[DYSidebarController alloc] init];
	__weak typeof(self) weakSelf = self;
	sc.onSelectPath = ^(NSString *path) {
		[weakSelf setPath:path];
	};
	self.sidebarController = sc;
	[sidebar addSubview:sc.scrollView];
	[NSLayoutConstraint activateConstraints:@[
		[sc.scrollView.topAnchor constraintEqualToAnchor:sidebar.topAnchor constant:4],
		[sc.scrollView.leadingAnchor constraintEqualToAnchor:sidebar.leadingAnchor],
		[sc.scrollView.trailingAnchor constraintEqualToAnchor:sidebar.trailingAnchor],
		[sc.scrollView.bottomAnchor constraintEqualToAnchor:dirBrowser.bottomAnchor],
	]];
}

- (void)setupPathBar {
	NSScrollView *scrollView = imgMatrix.enclosingScrollView;
	NSView *container = scrollView.superview;
	if (!container) return;

	NSPathControl *pc = [[NSPathControl alloc] initWithFrame:NSZeroRect];
	pc.pathStyle = NSPathStyleStandard;
	pc.controlSize = NSControlSizeSmall;
	pc.focusRingType = NSFocusRingTypeNone;
	pc.translatesAutoresizingMaskIntoConstraints = NO;
	pc.target = self;
	pc.action = @selector(pathControlClicked:);
	[container addSubview:pc];
	self.pathControl = pc;

	NSBox *sep = [[NSBox alloc] initWithFrame:NSZeroRect];
	sep.boxType = NSBoxSeparator;
	sep.translatesAutoresizingMaskIntoConstraints = NO;
	[container addSubview:sep];

	for (NSLayoutConstraint *c in [container.constraints copy]) {
		if ((c.firstItem == scrollView && c.firstAttribute == NSLayoutAttributeTop) ||
			(c.secondItem == scrollView && c.secondAttribute == NSLayoutAttributeTop)) {
			c.active = NO;
		}
	}
	[NSLayoutConstraint activateConstraints:@[
		[pc.topAnchor constraintEqualToAnchor:container.topAnchor constant:4],
		[pc.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:10],
		[pc.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-10],
		[pc.heightAnchor constraintEqualToConstant:22],
		[sep.topAnchor constraintEqualToAnchor:pc.bottomAnchor constant:4],
		[sep.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
		[sep.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
		[scrollView.topAnchor constraintEqualToAnchor:sep.bottomAnchor],
	]];
}

- (IBAction)pathControlClicked:(NSPathControl *)sender {
	NSPathComponentCell *clicked = sender.clickedPathComponentCell;
	if (clicked.URL.path) {
		[self setPath:clicked.URL.path];
	}
}

- (void)setupModernToolbar {
	self.window.toolbarStyle = NSWindowToolbarStyleUnified;
	self.window.titleVisibility = NSWindowTitleVisible;
	NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"CreeveyMainToolbar"];
	toolbar.delegate = self;
	toolbar.displayMode = NSToolbarDisplayModeIconOnly;
	toolbar.allowsUserCustomization = YES;
	toolbar.autosavesConfiguration = YES;
	self.window.toolbar = toolbar;
}

- (IBAction)toggleFolderBrowser:(id)sender {
	NSSplitView *sv = self.splitView;
	BOOL isCollapsed = statusFld.superview.hidden || statusFld.superview.frame.size.width < 1.0;
	CGFloat targetWidth = 0.0;
	if (isCollapsed) {
		CGFloat saved = [NSUserDefaults.standardUserDefaults floatForKey:@"MainWindowSplitViewSidebarWidth"];
		targetWidth = saved > 100.0 ? saved : 240.0;
	}
	[NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
		context.duration = 0.18;
		context.allowsImplicitAnimation = YES;
		[sv setPosition:targetWidth ofDividerAtIndex:0];
	}];
}

- (IBAction)toggleSubfoldersFromToolbar:(id)sender {
	self.subfoldersButton.state = (self.subfoldersButton.state == NSControlStateValueOn)
		? NSControlStateValueOff
		: NSControlStateValueOn;
	[self setRecurseSubfolders:self.subfoldersButton];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
	return @[
		DYToolbarToggleBrowserItemID,
		DYToolbarSubfoldersItemID,
		DYToolbarViewModeItemID,
		NSToolbarFlexibleSpaceItemIdentifier,
		DYToolbarSearchItemID,
		DYToolbarGroupFilterItemID,
		DYToolbarSortOrderItemID,
		DYToolbarShowFilenamesItemID,
		DYToolbarImageInfoItemID,
		DYToolbarSlideshowItemID,
	];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
	return @[
		DYToolbarToggleBrowserItemID,
		DYToolbarSubfoldersItemID,
		DYToolbarViewModeItemID,
		DYToolbarSearchItemID,
		DYToolbarGroupFilterItemID,
		DYToolbarSortOrderItemID,
		DYToolbarShowFilenamesItemID,
		DYToolbarImageInfoItemID,
		DYToolbarSlideshowItemID,
		NSToolbarSpaceItemIdentifier,
		NSToolbarFlexibleSpaceItemIdentifier,
	];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier willBeInsertedIntoToolbar:(BOOL)flag {
	if ([itemIdentifier isEqualToString:DYToolbarSearchItemID]) {
		NSSearchToolbarItem *searchItem = [[NSSearchToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
		searchItem.label = NSLocalizedString(@"Search", @"toolbar search item label");
		searchItem.paletteLabel = searchItem.label;
		searchItem.searchField.placeholderString = NSLocalizedString(@"Filter images", @"search placeholder");
		searchItem.searchField.delegate = self;
		searchItem.preferredWidthForSearchField = 180.0;
		return searchItem;
	}
	if ([itemIdentifier isEqualToString:DYToolbarViewModeItemID]) {
		NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
		item.label = NSLocalizedString(@"View", @"toolbar view mode label");
		item.paletteLabel = item.label;
		item.toolTip = NSLocalizedString(@"Switch between Grid and List View", @"");
		NSSegmentedControl *seg = [NSSegmentedControl segmentedControlWithImages:@[
			[NSImage imageWithSystemSymbolName:@"square.grid.2x2" accessibilityDescription:NSLocalizedString(@"Grid", @"")],
			[NSImage imageWithSystemSymbolName:@"list.bullet" accessibilityDescription:NSLocalizedString(@"List", @"")],
		] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(viewModeChanged:)];
		seg.selectedSegment = 0;
		self.viewModeControl = seg;
		item.view = seg;
		return item;
	}
	if ([itemIdentifier isEqualToString:DYToolbarGroupFilterItemID]) {
		NSMenuToolbarItem *menuItem = [[NSMenuToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
		menuItem.label = NSLocalizedString(@"Groups", @"toolbar groups item label");
		menuItem.paletteLabel = menuItem.label;
		menuItem.toolTip = NSLocalizedString(@"Filter or Assign Groups (F1–F12)", @"");
		menuItem.image = [NSImage imageWithSystemSymbolName:@"tag" accessibilityDescription:menuItem.label];
		menuItem.showsIndicator = YES;
		NSMenu *grpMenu = [[NSMenu alloc] initWithTitle:menuItem.label];
		NSMenuItem *allItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"All Images (F1)", @"") action:@selector(selectGroupFilter:) keyEquivalent:@""];
		allItem.tag = 0;
		allItem.target = self;
		[grpMenu addItem:allItem];
		[grpMenu addItem:[NSMenuItem separatorItem]];
		for (int g = 2; g <= 12; ++g) {
			NSMenuItem *gi = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Group %i (F%i)", @""), g, g]
														action:@selector(selectGroupFilter:)
												 keyEquivalent:@""];
			gi.tag = g;
			gi.target = self;
			[grpMenu addItem:gi];
		}
		[grpMenu addItem:[NSMenuItem separatorItem]];
		NSMenu *assignMenu = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"Tag Selected", @"")];
		NSMenuItem *clearItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Clear Groups (⌘F1)", @"") action:@selector(assignGroupToSelection:) keyEquivalent:@""];
		clearItem.tag = 1;
		clearItem.target = self;
		[assignMenu addItem:clearItem];
		[assignMenu addItem:[NSMenuItem separatorItem]];
		for (int g = 2; g <= 12; ++g) {
			NSMenuItem *ai = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Toggle Group %i (⌘F%i)", @""), g, g]
														action:@selector(assignGroupToSelection:)
												 keyEquivalent:@""];
			ai.tag = g;
			ai.target = self;
			[assignMenu addItem:ai];
		}
		NSMenuItem *assignParent = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Tag Selected…", @"") action:nil keyEquivalent:@""];
		assignParent.submenu = assignMenu;
		[grpMenu addItem:assignParent];
		menuItem.menu = grpMenu;
		return menuItem;
	}
	if ([itemIdentifier isEqualToString:DYToolbarSortOrderItemID]) {
		NSMenuToolbarItem *menuItem = [[NSMenuToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
		menuItem.label = NSLocalizedString(@"Sort", @"toolbar sort item label");
		menuItem.paletteLabel = menuItem.label;
		menuItem.toolTip = NSLocalizedString(@"Sort Order", @"toolbar sort item tooltip");
		menuItem.image = [NSImage imageWithSystemSymbolName:@"arrow.up.arrow.down" accessibilityDescription:menuItem.label];
		menuItem.showsIndicator = YES;
		NSMenu *sortMenu = [[NSMenu alloc] initWithTitle:menuItem.label];
		NSArray<NSDictionary *> *sortEntries = @[
			@{@"title": NSLocalizedString(@"Sort by Name", @""), @"tag": @201},
			@{@"title": NSLocalizedString(@"Sort by File Path", @""), @"tag": @207},
			@{@"title": NSLocalizedString(@"Sort by Last Modified", @""), @"tag": @202},
			@{@"title": NSLocalizedString(@"Sort by EXIF/Creation Date", @""), @"tag": @203},
			@{@"title": NSLocalizedString(@"Sort by Date Added", @""), @"tag": @204},
			@{@"title": NSLocalizedString(@"Sort by Type", @""), @"tag": @205},
			@{@"title": NSLocalizedString(@"Sort by Size", @""), @"tag": @206},
		];
		for (NSDictionary *entry in sortEntries) {
			NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:entry[@"title"] action:@selector(sortThumbnails:) keyEquivalent:@""];
			mi.tag = [entry[@"tag"] integerValue];
			mi.target = NSApp.delegate;
			[sortMenu addItem:mi];
		}
		menuItem.menu = sortMenu;
		return menuItem;
	}

	NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
	if ([itemIdentifier isEqualToString:DYToolbarToggleBrowserItemID]) {
		item.label = NSLocalizedString(@"Folders", @"toolbar folders item label");
		item.paletteLabel = item.label;
		item.toolTip = NSLocalizedString(@"Show or Hide Folder Browser", @"toolbar folders item tooltip");
		item.image = [NSImage imageWithSystemSymbolName:@"sidebar.leading" accessibilityDescription:item.label];
		item.target = self;
		item.action = @selector(toggleFolderBrowser:);
	} else if ([itemIdentifier isEqualToString:DYToolbarSubfoldersItemID]) {
		item.label = NSLocalizedString(@"Subfolders", @"toolbar subfolders item label");
		item.paletteLabel = item.label;
		item.toolTip = NSLocalizedString(@"Include Subfolders (⌘F)", @"toolbar subfolders item tooltip");
		item.image = [NSImage imageWithSystemSymbolName:@"folder.badge.gearshape" accessibilityDescription:item.label];
		item.target = self;
		item.action = @selector(toggleSubfoldersFromToolbar:);
	} else if ([itemIdentifier isEqualToString:DYToolbarShowFilenamesItemID]) {
		item.label = NSLocalizedString(@"Filenames", @"toolbar filenames item label");
		item.paletteLabel = item.label;
		item.toolTip = NSLocalizedString(@"Show File Names", @"toolbar filenames item tooltip");
		item.image = [NSImage imageWithSystemSymbolName:@"text.below.photo" accessibilityDescription:item.label];
		item.target = NSApp.delegate;
		item.action = @selector(doShowFilenames:);
	} else if ([itemIdentifier isEqualToString:DYToolbarImageInfoItemID]) {
		item.label = NSLocalizedString(@"Info", @"toolbar info item label");
		item.paletteLabel = item.label;
		item.toolTip = NSLocalizedString(@"Toggle Inspector", @"toolbar info item tooltip");
		item.image = [NSImage imageWithSystemSymbolName:@"info.circle" accessibilityDescription:item.label];
		item.target = self;
		item.action = @selector(toggleInspector:);
	} else if ([itemIdentifier isEqualToString:DYToolbarSlideshowItemID]) {
		item.label = NSLocalizedString(@"Slideshow", @"toolbar slideshow item label");
		item.paletteLabel = item.label;
		item.toolTip = NSLocalizedString(@"Begin Slideshow", @"toolbar slideshow item tooltip");
		item.image = [NSImage imageWithSystemSymbolName:@"play.fill" accessibilityDescription:item.label];
		item.target = nil;
		item.action = @selector(openSelectedFiles:);
	}
	return item;
}

- (BOOL)validateToolbarItem:(NSToolbarItem *)item {
	NSToolbarItemIdentifier ident = item.itemIdentifier;
	if ([ident isEqualToString:DYToolbarSubfoldersItemID]) {
		return self.subfoldersButton.enabled;
	}
	if ([ident isEqualToString:DYToolbarSlideshowItemID]) {
		return slidesBtn.enabled;
	}
	return YES;
}

#pragma mark - Grid / List View & Search

- (void)setupListView {
	NSScrollView *gridScroll = imgMatrix.enclosingScrollView;
	NSView *container = gridScroll.superview;
	if (!container) return;

	NSTableView *tv = [[NSTableView alloc] initWithFrame:NSZeroRect];
	tv.usesAlternatingRowBackgroundColors = YES;
	tv.allowsMultipleSelection = YES;
	tv.rowHeight = 28.0;
	tv.dataSource = self;
	tv.delegate = self;
	tv.target = self;
	tv.doubleAction = @selector(listViewDoubleClicked:);
	[tv setDraggingSourceOperationMask:NSDragOperationCopy | NSDragOperationMove | NSDragOperationDelete forLocal:NO];

	NSTableColumn *nameCol = [[NSTableColumn alloc] initWithIdentifier:@"name"];
	nameCol.title = NSLocalizedString(@"Name", @"list column");
	nameCol.width = 280.0;
	nameCol.minWidth = 140.0;
	[tv addTableColumn:nameCol];

	NSTableColumn *dimCol = [[NSTableColumn alloc] initWithIdentifier:@"dimensions"];
	dimCol.title = NSLocalizedString(@"Dimensions", @"list column");
	dimCol.width = 110.0;
	[tv addTableColumn:dimCol];

	NSTableColumn *sizeCol = [[NSTableColumn alloc] initWithIdentifier:@"size"];
	sizeCol.title = NSLocalizedString(@"Size", @"list column");
	sizeCol.width = 85.0;
	[tv addTableColumn:sizeCol];

	NSTableColumn *kindCol = [[NSTableColumn alloc] initWithIdentifier:@"kind"];
	kindCol.title = NSLocalizedString(@"Kind", @"list column");
	kindCol.width = 70.0;
	[tv addTableColumn:kindCol];

	NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	sv.documentView = tv;
	sv.hasVerticalScroller = YES;
	sv.autohidesScrollers = YES;
	sv.borderType = NSNoBorder;
	sv.translatesAutoresizingMaskIntoConstraints = NO;
	sv.hidden = YES;

	[container addSubview:sv positioned:NSWindowBelow relativeTo:self.emptyStateView];
	[NSLayoutConstraint activateConstraints:@[
		[sv.topAnchor constraintEqualToAnchor:gridScroll.topAnchor],
		[sv.leadingAnchor constraintEqualToAnchor:gridScroll.leadingAnchor],
		[sv.trailingAnchor constraintEqualToAnchor:gridScroll.trailingAnchor],
		[sv.bottomAnchor constraintEqualToAnchor:gridScroll.bottomAnchor],
	]];

	self.listTableView = tv;
	self.listScrollView = sv;
}

- (IBAction)viewModeChanged:(NSSegmentedControl *)sender {
	BOOL isList = (sender.selectedSegment == 1);
	[NSUserDefaults.standardUserDefaults setInteger:(isList ? 1 : 0) forKey:@"MainWindowViewMode"];
	imgMatrix.enclosingScrollView.hidden = isList;
	self.listScrollView.hidden = !isList;
	if (isList) {
		[self.listTableView reloadData];
		[self.listTableView selectRowIndexes:imgMatrix.selectedIndexes byExtendingSelection:NO];
		[self.window makeFirstResponder:self.listTableView];
	} else {
		[self.window makeFirstResponder:imgMatrix];
	}
}

- (IBAction)listViewDoubleClicked:(id)sender {
	if (self.listTableView.clickedRow >= 0) {
		[NSApp sendAction:@selector(openSelectedFiles:) to:nil from:sender];
	}
}

- (void)controlTextDidChange:(NSNotification *)obj {
	NSSearchField *sf = obj.object;
	if (![sf isKindOfClass:[NSSearchField class]]) return;
	self.searchQuery = sf.stringValue ?: @"";
	[self applySearchFilter];
}

- (void)applySearchFilter {
	[self clearImageCacheQueue];
	[displayedFilenames removeAllObjects];
	NSString *q = self.searchQuery;
	for (NSString *path in filenames) {
		if (currCat > 1 && ![appDelegate.cats[currCat - 2] containsObject:path]) {
			continue;
		}
		if (q.length > 0 && ![path.lastPathComponent localizedCaseInsensitiveContainsString:q]) {
			continue;
		}
		[displayedFilenames addObject:path];
	}
	[imgMatrix removeAllImages];
	for (NSString *origPath in displayedFilenames) {
		NSString *theFile = ResolveAliasToPath(origPath);
		NSImage *thumb = [appDelegate.thumbsCache imageForKey:theFile];
		[imgMatrix addImage:thumb withFilename:origPath];
	}
	[self.listTableView reloadData];
	[self updateStatusFld];
	[self updateEmptyState];
	slidesBtn.enabled = (displayedFilenames.count > 0);
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
	return displayedFilenames.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
	if (row < 0 || row >= (NSInteger)displayedFilenames.count) return nil;
	NSString *origPath = displayedFilenames[row];
	NSString *resolved = ResolveAliasToPath(origPath);
	NSString *ident = tableColumn.identifier;

	if ([ident isEqualToString:@"name"]) {
		NSTableCellView *cell = [tableView makeViewWithIdentifier:@"ListNameCell" owner:self];
		if (!cell) {
			cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 260, 28)];
			cell.identifier = @"ListNameCell";
			NSImageView *iv = [[NSImageView alloc] initWithFrame:NSZeroRect];
			iv.translatesAutoresizingMaskIntoConstraints = NO;
			iv.imageScaling = NSImageScaleProportionallyUpOrDown;
			[cell addSubview:iv];
			cell.imageView = iv;
			NSTextField *tf = [NSTextField labelWithString:@""];
			tf.translatesAutoresizingMaskIntoConstraints = NO;
			tf.lineBreakMode = NSLineBreakByTruncatingMiddle;
			tf.font = [NSFont systemFontOfSize:13];
			[cell addSubview:tf];
			cell.textField = tf;
			[NSLayoutConstraint activateConstraints:@[
				[iv.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
				[iv.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
				[iv.widthAnchor constraintEqualToConstant:20],
				[iv.heightAnchor constraintEqualToConstant:20],
				[tf.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:8],
				[tf.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4],
				[tf.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
			]];
		}
		cell.textField.stringValue = origPath.lastPathComponent;
		cell.imageView.image = [appDelegate.thumbsCache imageForKey:resolved] ?: _loadingImage;
		return cell;
	}

	NSTextField *tf = [tableView makeViewWithIdentifier:@"ListTextCell" owner:self];
	if (!tf) {
		tf = [NSTextField labelWithString:@""];
		tf.identifier = @"ListTextCell";
		tf.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
		tf.textColor = NSColor.secondaryLabelColor;
		tf.lineBreakMode = NSLineBreakByTruncatingTail;
	}
	DYImageInfo *info = [appDelegate.thumbsCache infoForKey:resolved];
	if ([ident isEqualToString:@"dimensions"]) {
		tf.stringValue = info ? info.pixelSizeAsString : @"–";
	} else if ([ident isEqualToString:@"size"]) {
		if (info) {
			tf.stringValue = FileSize2String(info->fileSize);
		} else {
			unsigned long long sz = [[NSFileManager.defaultManager attributesOfItemAtPath:resolved error:NULL] fileSize];
			tf.stringValue = sz ? FileSize2String(sz) : @"–";
		}
	} else if ([ident isEqualToString:@"kind"]) {
		NSString *ext = resolved.pathExtension.uppercaseString;
		tf.stringValue = ext.length ? ext : @"–";
	}
	return tf;
}

- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
	if (row < 0 || row >= (NSInteger)displayedFilenames.count) return nil;
	return [NSURL fileURLWithPath:displayedFilenames[row] isDirectory:NO];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
	if (self.listScrollView.hidden) return;
	[imgMatrix.selectedIndexes removeAllIndexes];
	[imgMatrix.selectedIndexes addIndexes:self.listTableView.selectedRowIndexes];
	[imgMatrix setNeedsDisplay:YES];
	[self wrappingMatrixSelectionDidChange:imgMatrix.selectedIndexes];
}

#pragma mark - Docked Right-Side Inspector

- (void)setupInspectorPane {
	NSSplitView *sv = self.splitView;
	NSVisualEffectView *panel = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 270, sv.bounds.size.height)];
	panel.material = NSVisualEffectMaterialSidebar;
	panel.blendingMode = NSVisualEffectBlendingModeBehindWindow;
	panel.state = NSVisualEffectStateFollowsWindowActiveState;
	panel.hidden = YES;

	NSTextField *titleFld = [NSTextField labelWithString:NSLocalizedString(@"Info", @"inspector title")];
	titleFld.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
	titleFld.translatesAutoresizingMaskIntoConstraints = NO;
	[panel addSubview:titleFld];

	NSButton *moreCheck = [NSButton checkboxWithTitle:NSLocalizedString(@"More EXIF", @"more exif toggle")
											   target:self
											   action:@selector(inspectorMoreExifToggled:)];
	moreCheck.controlSize = NSControlSizeSmall;
	moreCheck.font = [NSFont systemFontOfSize:11];
	moreCheck.translatesAutoresizingMaskIntoConstraints = NO;
	[panel addSubview:moreCheck];
	self.inspectorMoreExifCheck = moreCheck;

	NSBox *sep = [[NSBox alloc] initWithFrame:NSZeroRect];
	sep.boxType = NSBoxSeparator;
	sep.translatesAutoresizingMaskIntoConstraints = NO;
	[panel addSubview:sep];

	NSImageView *preview = [[NSImageView alloc] initWithFrame:NSZeroRect];
	preview.imageScaling = NSImageScaleProportionallyUpOrDown;
	preview.translatesAutoresizingMaskIntoConstraints = NO;
	[panel addSubview:preview];
	self.inspectorPreviewView = preview;

	NSScrollView *tvScroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	tvScroll.drawsBackground = NO;
	tvScroll.borderType = NSNoBorder;
	tvScroll.hasVerticalScroller = YES;
	tvScroll.autohidesScrollers = YES;
	tvScroll.translatesAutoresizingMaskIntoConstraints = NO;

	NSTextView *tv = [[NSTextView alloc] initWithFrame:NSZeroRect];
	tv.editable = NO;
	tv.selectable = YES;
	tv.drawsBackground = NO;
	tv.textContainerInset = NSMakeSize(10, 8);
	tv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	tvScroll.documentView = tv;
	[panel addSubview:tvScroll];
	self.inspectorTextView = tv;

	[NSLayoutConstraint activateConstraints:@[
		[titleFld.topAnchor constraintEqualToAnchor:panel.topAnchor constant:10],
		[titleFld.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:14],
		[moreCheck.centerYAnchor constraintEqualToAnchor:titleFld.centerYAnchor],
		[moreCheck.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-12],
		[sep.topAnchor constraintEqualToAnchor:titleFld.bottomAnchor constant:8],
		[sep.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
		[sep.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
		[preview.topAnchor constraintEqualToAnchor:sep.bottomAnchor constant:10],
		[preview.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:14],
		[preview.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-14],
		[preview.heightAnchor constraintEqualToConstant:140],
		[tvScroll.topAnchor constraintEqualToAnchor:preview.bottomAnchor constant:8],
		[tvScroll.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
		[tvScroll.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
		[tvScroll.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor],
	]];

	self.inspectorView = panel;
	[sv addSubview:panel];
}

- (IBAction)toggleInspector:(id)sender {
	BOOL willShow = self.inspectorView.hidden;
	[NSUserDefaults.standardUserDefaults setBool:willShow forKey:@"MainWindowInspectorOpen"];
	NSSplitView *sv = self.splitView;
	if (willShow) {
		self.inspectorView.hidden = NO;
		CGFloat totalW = sv.bounds.size.width;
		[sv setPosition:MAX(360.0, totalW - 270.0) ofDividerAtIndex:1];
		[self updateDockedInspector];
	} else {
		self.inspectorView.hidden = YES;
		[sv adjustSubviews];
	}
}

- (IBAction)inspectorMoreExifToggled:(id)sender {
	[self updateDockedInspector];
}

- (void)updateDockedInspector {
	if (!self.inspectorView || self.inspectorView.hidden) return;
	NSMutableIndexSet *selectedIndexes = imgMatrix.selectedIndexes;
	NSMutableAttributedString *attStr;
	if (selectedIndexes.count == 1) {
		NSString *path = imgMatrix.firstSelectedFilename;
		self.inspectorPreviewView.image = [appDelegate.thumbsCache imageForKey:ResolveAliasToPath(path)] ?: _loadingImage;
		BOOL moreExif = (self.inspectorMoreExifCheck.state == NSControlStateValueOn);
		attStr = Fileinfo2EXIFString(path, appDelegate.thumbsCache, moreExif);
	} else {
		self.inspectorPreviewView.image = nil;
		NSString *s = selectedIndexes.count == 0
			? NSLocalizedString(@"No Selection", @"")
			: [NSString stringWithFormat:NSLocalizedString(@"%lu Items Selected", @""), (unsigned long)selectedIndexes.count];
		attStr = [[NSMutableAttributedString alloc] initWithString:s attributes:@{
			NSFontAttributeName: [NSFont systemFontOfSize:12],
		}];
	}
	[attStr addAttribute:NSForegroundColorAttributeName value:NSColor.labelColor range:NSMakeRange(0, attStr.length)];
	[self.inspectorTextView.textStorage setAttributedString:attStr];
}

- (IBAction)selectGroupFilter:(NSMenuItem *)sender {
	short int c = (short int)sender.tag;
	if (currCat == c || (currCat == 0 && c == 0)) return;
	currCat = c ? c : 1;
	stopCaching = 1;
	currentFilesDeletable = NO;
	filenamesDone = NO;
	slidesBtn.enabled = NO;
	[NSThread detachNewThreadSelector:@selector(loadImages:) toTarget:self withObject:nil];
}

- (IBAction)assignGroupToSelection:(NSMenuItem *)sender {
	NSArray *a = imgMatrix.selectedFilenames;
	if (!a.count) { NSBeep(); return; }
	short int c = (short int)sender.tag;
	NSMutableSet * __strong *cats = appDelegate.cats;
	for (id fname in a) {
		if (c == 1) {
			for (short j = 0; j < NUM_FNKEY_CATS; ++j)
				[cats[j] removeObject:fname];
		} else {
			if ([cats[c - 2] containsObject:fname])
				[cats[c - 2] removeObject:fname];
			else
				[cats[c - 2] addObject:fname];
		}
	}
	[appDelegate updateCats];
	[imgMatrix setNeedsDisplay:YES];
	if (!currCat || (c && c != currCat)) {
		[self updateStatusString:[NSString stringWithFormat:NSLocalizedString(@"%u image(s) updated for Group %i", @""), (unsigned int)a.count, c]];
		[self performSelector:@selector(updateStatusFld) withObject:nil afterDelay:2];
		return;
	}
	stopCaching = 1;
	currentFilesDeletable = NO;
	filenamesDone = NO;
	slidesBtn.enabled = NO;
	[NSThread detachNewThreadSelector:@selector(loadImages:) toTarget:self withObject:nil];
}

- (NSString *)groupBadgeForFile:(NSString *)s {
	NSMutableSet * __strong *cats = appDelegate.cats;
	for (short j = 0; j < NUM_FNKEY_CATS; ++j) {
		if ([cats[j] containsObject:s]) {
			return [NSString stringWithFormat:@"G%i", j + 2];
		}
	}
	return nil;
}

#pragma mark - Quick Look

- (IBAction)toggleQuickLookPanel:(id)sender {
	if (QLPreviewPanel.sharedPreviewPanelExists && QLPreviewPanel.sharedPreviewPanel.visible) {
		[QLPreviewPanel.sharedPreviewPanel orderOut:nil];
	} else {
		[QLPreviewPanel.sharedPreviewPanel makeKeyAndOrderFront:nil];
	}
}

- (BOOL)acceptsPreviewPanelControl:(QLPreviewPanel *)panel {
	return YES;
}

- (void)beginPreviewPanelControl:(QLPreviewPanel *)panel {
	panel.dataSource = self;
	panel.delegate = self;
}

- (void)endPreviewPanelControl:(QLPreviewPanel *)panel {
	panel.dataSource = nil;
	panel.delegate = nil;
}

- (NSInteger)numberOfPreviewItemsInPreviewPanel:(QLPreviewPanel *)panel {
	return imgMatrix.selectedFilenames.count;
}

- (id<QLPreviewItem>)previewPanel:(QLPreviewPanel *)panel previewItemAtIndex:(NSInteger)index {
	NSArray *selected = imgMatrix.selectedFilenames;
	if (index < 0 || index >= (NSInteger)selected.count) return nil;
	return [NSURL fileURLWithPath:ResolveAliasToPath(selected[index])];
}

@end
