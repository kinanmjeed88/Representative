import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:representative/app_state.dart';
import 'package:representative/config.dart';
import 'package:representative/models.dart';
import 'package:representative/product_image.dart';
import 'package:representative/screens/accounts_screen.dart';
import 'package:representative/screens/products_screen.dart';
import 'package:representative/widgets.dart';

Profile _secondary(Map<String, dynamic> permissions) => Profile(
      id: 'secondary-id',
      email: 'worker@example.com',
      displayName: 'Worker',
      role: 'secondary',
      isActive: true,
      permissions: permissions,
    );

void main() {
  group('product image model', () {
    test('imageUrl round-trips through fromMap/toMap', () {
      const url =
          'https://example.supabase.co/storage/v1/object/public/product-images/store/a.jpg';
      final product = Product.fromMap(<String, dynamic>{
        'id': 'p1',
        'name': 'حليب',
        'price': 2,
        'stock': 4,
        'is_active': true,
        'image_url': url,
      });
      expect(product.imageUrl, url);
      expect(product.toMap()['image_url'], url);
    });

    test('missing or empty image_url stays null', () {
      final missing = Product.fromMap(<String, dynamic>{
        'id': 'p1',
        'name': 'حليب',
        'price': 2,
        'stock': 4,
        'is_active': true,
      });
      expect(missing.imageUrl, isNull);
      final empty = Product.fromMap(<String, dynamic>{
        'id': 'p1',
        'name': 'حليب',
        'price': 2,
        'stock': 4,
        'is_active': true,
        'image_url': '',
      });
      expect(empty.imageUrl, isNull);
    });
  });

  group('full-access permissions', () {
    test('full access passes every permission key like the main account', () {
      final full = _secondary(<String, dynamic>{kPermFullAccess: true});
      expect(full.isMain, isFalse);
      expect(full.hasFullAccess, isTrue);
      expect(full.hasAllPermissions, isTrue);
      for (final key in kAllPermissionKeys) {
        expect(full.can(key), isTrue, reason: key);
      }
    });

    test('edit/delete invoice permissions stay independent', () {
      final editOnly = _secondary(<String, dynamic>{kPermEditOrders: true});
      expect(editOnly.can(kPermEditOrders), isTrue);
      expect(editOnly.can(kPermDeleteOrders), isFalse);
      expect(editOnly.hasFullAccess, isFalse);
      expect(editOnly.hasAllPermissions, isFalse);

      final deleteOnly =
          _secondary(<String, dynamic>{kPermDeleteOrders: true});
      expect(deleteOnly.can(kPermDeleteOrders), isTrue);
      expect(deleteOnly.can(kPermEditOrders), isFalse);
    });

    test('individually granted keys also count as all permissions', () {
      final granted = _secondary(<String, dynamic>{
        for (final key in kAllPermissionKeys) key: true,
      });
      expect(granted.hasAllPermissions, isTrue);
    });

    test('permission catalog is complete and defaults are safe', () {
      expect(kAllPermissionKeys, contains(kPermEditOrders));
      expect(kAllPermissionKeys, contains(kPermDeleteOrders));
      expect(kAllPermissionKeys, contains(kPermFullAccess));
      for (final key in kAllPermissionKeys) {
        expect(kMainPermissions[key], isTrue, reason: key);
        expect(kPermissionLabels[key], isNotNull, reason: key);
        expect(kPermissionLabels[key], isNot(key), reason: key);
      }
      expect(kDefaultSecondaryPermissions[kPermEditOrders], isFalse);
      expect(kDefaultSecondaryPermissions[kPermDeleteOrders], isFalse);
      expect(kDefaultSecondaryPermissions[kPermFullAccess], isFalse);
      expect(kDefaultSecondaryPermissions[kPermCreateOrder], isTrue);
    });
  });

  group('product image helpers', () {
    test('extension parsing and support checks', () {
      expect(productImageExtension('Photo.JPEG'), 'jpeg');
      expect(productImageExtension('a.PNG?download=1'), 'png');
      expect(productImageExtension('no-extension'), '');
      expect(productImageExtension('trailing.'), '');

      expect(isSupportedProductImageExtension('jpg'), isTrue);
      expect(isSupportedProductImageExtension('WebP'), isTrue);
      expect(isSupportedProductImageExtension('gif'), isFalse);
      expect(isSupportedProductImageExtension('heic'), isFalse);

      expect(canonicalProductImageExtension('JPEG'), 'jpg');
      expect(productImageContentType('jpg'), 'image/jpeg');
      expect(productImageContentType('png'), 'image/png');
      expect(productImageContentType('webp'), 'image/webp');
      expect(productImageContentType('gif'), isNull);
    });

    test('storage paths are store-scoped with an unguessable name', () {
      expect(
        productImageStoragePath(
          storeId: 'store-1',
          extension: 'jpeg',
          token: 'abc123',
        ),
        'store-1/abc123.jpg',
      );
      final token = randomProductImageToken();
      expect(token.length, 32);
      expect(token, matches(RegExp(r'^[0-9a-f]{32}$')));
    });

    test('public URLs map back to bucket paths, foreign URLs do not', () {
      expect(
        productImageStoragePathFromUrl(
          'https://x.supabase.co/storage/v1/object/public/product-images/store-1/a.jpg?v=1',
        ),
        'store-1/a.jpg',
      );
      expect(
        productImageStoragePathFromUrl('https://example.com/other.jpg'),
        isNull,
      );
      expect(productImageStoragePathFromUrl(null), isNull);
      expect(productImageStoragePathFromUrl(''), isNull);
    });
  });

  group('product image widgets', () {
    testWidgets('thumbnail falls back to an icon without an image',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ProductThumbnail(imageUrl: null))),
      );
      expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('hero renders nothing without an image', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ProductImageHero(imageUrl: ''))),
      );
      expect(find.byType(Image), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('broken image URLs degrade to placeholders, not errors',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: <Widget>[
                ProductThumbnail(imageUrl: 'https://invalid.invalid/a.jpg'),
                ProductImageHero(imageUrl: 'https://invalid.invalid/b.jpg'),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    });
  });

  group('product form and accounts UI', () {
    final app = AppState.instance;

    setUp(() {
      app.profile = Profile(
        id: 'main',
        email: 'owner@example.com',
        displayName: 'Owner',
        role: 'main',
        isActive: true,
        permissions: const <String, dynamic>{},
      );
      app.mainProfile = app.profile;
      app.subAccounts = <Profile>[];
      app.products = <Product>[];
    });

    tearDown(() {
      app.profile = null;
      app.mainProfile = null;
      app.subAccounts = <Profile>[];
      app.products = <Product>[];
    });

    testWidgets('new product form offers image picking', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(home: ProductFormDialog()),
      );
      expect(find.text('صورة المادة'), findsOneWidget);
      expect(find.text('اختيار صورة'), findsOneWidget);
      expect(find.text('لا توجد صورة'), findsOneWidget);
    });

    testWidgets('editing a product with an image offers change/remove',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final product = Product(
        id: 'p1',
        name: 'حليب',
        price: 2,
        stock: 3,
        isActive: true,
        imageUrl: 'https://invalid.invalid/milk.jpg',
      );
      await tester.pumpWidget(
        MaterialApp(home: ProductFormDialog(existing: product)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('تغيير الصورة'), findsOneWidget);
      expect(find.text('إزالة الصورة'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('products list shows a thumbnail before the name',
        (tester) async {
      app.products = <Product>[
        Product(
          id: 'p1',
          name: 'بطاطس',
          price: 1,
          stock: 48,
          unit: 'كغ',
          isActive: true,
        ),
      ];
      await tester.pumpWidget(const MaterialApp(home: ProductsScreen()));
      await tester.pump();
      expect(find.byType(ProductThumbnail), findsWidgets);
      expect(find.text('بطاطس'), findsOneWidget);
    });

    testWidgets('account form full-access switch grants every permission',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(const MaterialApp(home: AccountsScreen()));
      await tester.tap(find.text('حساب جديد'));
      await tester.pumpAndSettle();

      final switchFinder = find.byKey(
        const ValueKey<String>('full-access-switch'),
      );
      expect(switchFinder, findsOneWidget);
      expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);

      await tester.ensureVisible(switchFinder);
      await tester.tap(switchFinder);
      await tester.pump();
      expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);

      // Every individual permission is now checked, including invoice
      // edit and delete.
      for (final label in <String>['تعديل الفواتير', 'حذف الفواتير']) {
        final tile = tester.widget<CheckboxListTile>(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(CheckboxListTile),
          ),
        );
        expect(tile.value, isTrue, reason: label);
      }
    });

    testWidgets('full-access account shows the full permissions badge',
        (tester) async {
      app.subAccounts = <Profile>[
        _secondary(<String, dynamic>{kPermFullAccess: true}),
      ];
      await tester.pumpWidget(const MaterialApp(home: AccountsScreen()));
      await tester.pump();
      expect(find.text('صلاحيات كاملة كالحساب الرئيسي'), findsOneWidget);
    });
  });
}
