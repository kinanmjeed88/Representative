import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../config.dart';
import '../digit_style.dart';
import '../models.dart';
import '../product_image.dart';
import '../utils.dart';
import '../widgets.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final TextEditingController _search = TextEditingController();
  bool _searchOpen = false;
  String? _togglingProductId;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) _search.clear();
    });
  }

  Future<void> _add(BuildContext context) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => const ProductFormDialog(),
    );
  }

  Future<void> _edit(BuildContext context, Product p) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => ProductFormDialog(existing: p),
    );
  }

  Future<void> _toggleActive(Product p, bool value) async {
    if (_togglingProductId != null) return;
    setState(() => _togglingProductId = p.id);
    final error = await AppState.instance.saveProduct(
      id: p.id,
      name: p.name,
      price: p.price,
      unit: p.unit,
      stock: p.stock,
      category: p.category,
      isActive: value,
    );
    if (!mounted) return;
    setState(() => _togglingProductId = null);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error)),
      );
    }
  }

  String _details(Product product, bool showPrices) {
    final app = AppState.instance;
    final details = <String>[
      if (showPrices)
        '${app.moneyText(product.price)} د.ع / ${product.unit}'
      else
        product.unit,
      if (product.category.isNotEmpty) product.category,
      'المخزون: ${app.numberText(product.stock)}',
    ];
    return details.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    final canManage = app.isMain ||
        (app.profile?.can(kPermManageProducts) ?? false);
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: AppPageAppBar(
        title: _searchOpen
            ? TextField(
                controller: _search,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'بحث عن مادة',
                  border: InputBorder.none,
                ),
              )
            : const Text('المواد'),
        actions: <Widget>[
          IconButton(
            tooltip: _searchOpen ? 'إغلاق البحث' : 'بحث عن مادة',
            icon: Icon(_searchOpen ? Icons.close : Icons.search),
            onPressed: _toggleSearch,
          ),
        ],
      ),
      floatingActionButton: canManage
          ? FloatingActionButton.extended(
              onPressed: () => _add(context),
              icon: const Icon(Icons.add),
              label: const Text('مادة جديدة'),
            )
          : null,
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) {
          if (app.products.isEmpty) {
            return const EmptyState(
              icon: Icons.inventory,
              message: 'لا توجد مواد بعد',
            );
          }
          final q = normalize(_search.text);
          final products = app.products
              .where((p) =>
                  q.isEmpty ||
                  normalize(p.name).contains(q) ||
                  normalize(p.category).contains(q))
              .toList();
          if (products.isEmpty) {
            return const EmptyState(
              icon: Icons.search_off,
              message: 'لا توجد مواد مطابقة لبحثك',
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
            itemCount: products.length,
            itemBuilder: (context, i) {
              final p = products[i];
              return Card(
                elevation: 0,
                margin: const EdgeInsets.symmetric(vertical: 3),
                color: scheme.surfaceContainerHighest,
                child: ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  leading: ProductThumbnail(imageUrl: p.imageUrl),
                  title: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      p.name,
                      maxLines: 1,
                      softWrap: false,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  subtitle: Text(
                    _details(p, app.pricesEnabled),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: canManage
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Switch(
                              value: p.isActive,
                              onChanged: _togglingProductId == null
                                  ? (v) => _toggleActive(p, v)
                                  : null,
                            ),
                            IconButton(
                              tooltip: 'تعديل المادة',
                              icon: const Icon(Icons.edit, size: 20),
                              onPressed: () => _edit(context, p),
                            ),
                          ],
                        )
                      : null,
                  onTap: canManage ? () => _edit(context, p) : null,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class ProductFormDialog extends StatefulWidget {
  const ProductFormDialog({super.key, this.existing});
  final Product? existing;

  @override
  State<ProductFormDialog> createState() => ProductFormDialogState();
}

class ProductFormDialogState extends State<ProductFormDialog> {
  late final TextEditingController _name;
  late final TextEditingController _price;
  late final TextEditingController _unit;
  late final TextEditingController _stock;
  late final TextEditingController _category;
  late bool _isActive;
  bool _saving = false;
  String? _error;
  Uint8List? _pendingImageBytes;
  String? _pendingImageExtension;
  bool _removeImage = false;

  bool get _hasExistingImage =>
      !_removeImage && (widget.existing?.imageUrl?.trim().isNotEmpty ?? false);

  bool get _hasImage => _pendingImageBytes != null || _hasExistingImage;

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 85,
    );
    if (!mounted || picked == null) return;
    final sourceName = picked.name.isNotEmpty ? picked.name : picked.path;
    final extension =
        canonicalProductImageExtension(productImageExtension(sourceName));
    if (!isSupportedProductImageExtension(extension)) {
      setState(
        () => _error = 'صيغة الصورة غير مدعومة. اختر صورة JPG أو PNG أو WebP.',
      );
      return;
    }
    final bytes = await picked.readAsBytes();
    if (!mounted) return;
    if (bytes.isEmpty) {
      setState(() => _error = 'تعذّر قراءة الصورة المختارة.');
      return;
    }
    if (bytes.length > kMaxProductImageBytes) {
      setState(() => _error = 'حجم الصورة كبير جداً. الحد الأقصى 5 ميغابايت.');
      return;
    }
    setState(() {
      _pendingImageBytes = bytes;
      _pendingImageExtension = extension;
      _removeImage = false;
      _error = null;
    });
  }

  void _removeCurrentImage() {
    setState(() {
      _pendingImageBytes = null;
      _pendingImageExtension = null;
      _removeImage = true;
    });
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    final app = AppState.instance;
    _price = TextEditingController(
      text: e == null ? '' : app.numberText(e.price),
    );
    _unit = TextEditingController(text: e?.unit ?? 'قطعة');
    _stock = TextEditingController(
      text: app.numberText(e?.stock ?? 0),
    );
    _category = TextEditingController(text: e?.category ?? '');
    _isActive = e?.isActive ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _unit.dispose();
    _stock.dispose();
    _category.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final pricesEnabled = AppState.instance.pricesEnabled;
    final parsedPrice = parseNumber(_price.text);
    final price = pricesEnabled ? parsedPrice : widget.existing?.price ?? 0;
    final stock = parseInteger(_stock.text);
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'اسم المادة مطلوب.');
      return;
    }
    if (pricesEnabled && (price == null || !price.isFinite || price < 0)) {
      setState(() => _error = 'أدخل سعراً رقماً صحيحاً وغير سالب.');
      return;
    }
    if (stock == null || stock < 0) {
      setState(() => _error = 'أدخل مخزوناً صحيحاً وغير سالب.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final err = await AppState.instance.saveProduct(
      id: widget.existing?.id,
      name: _name.text,
      price: price ?? 0,
      unit: _unit.text,
      stock: stock,
      category: _category.text,
      isActive: _isActive,
      imageUrl: widget.existing?.imageUrl,
      imageBytes: _pendingImageBytes,
      imageExtension: _pendingImageExtension,
      clearImage: _removeImage,
    );
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _saving = false;
        _error = err;
      });
      return;
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final pricesEnabled = AppState.instance.pricesEnabled;
    return AlertDialog(
      title: Text(widget.existing == null ? 'مادة جديدة' : 'تعديل المادة'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                'صورة المادة',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            const SizedBox(height: 8),
            _ProductImagePreview(
              pendingBytes: _pendingImageBytes,
              existingUrl: _hasExistingImage
                  ? widget.existing?.imageUrl
                  : null,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.start,
              children: <Widget>[
                OutlinedButton.icon(
                  onPressed: _saving ? null : _pickImage,
                  icon: const Icon(Icons.photo_library_outlined),
                  label: Text(
                    _pendingImageBytes != null || _hasExistingImage
                        ? 'تغيير الصورة'
                        : 'اختيار صورة',
                  ),
                ),
                if (_hasImage)
                  TextButton.icon(
                    onPressed: _saving ? null : _removeCurrentImage,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('إزالة الصورة'),
                  ),
              ],
            ),
            Text(
              'JPG أو PNG أو WebP — حتى 5 ميغابايت. تظهر أثناء إضافة المادة للفاتورة.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'اسم المادة',
                border: OutlineInputBorder(),
              ),
            ),
            if (pricesEnabled) ...<Widget>[
              const SizedBox(height: 12),
              TextField(
                controller: _price,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'السعر (د.ع)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _unit,
              decoration: const InputDecoration(
                labelText: 'الوحدة (قطعة/كغ/علبة)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _stock,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'المخزون',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _category,
              decoration: const InputDecoration(
                labelText: 'التصنيف',
                border: OutlineInputBorder(),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('متاحة للبيع'),
              value: _isActive,
              onChanged: (v) => setState(() => _isActive = v),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  height: 18,
                  width: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('حفظ'),
        ),
      ],
    );
  }
}

/// Preview area at the top of the product form: the just-picked bytes, the
/// existing remote image, or an empty placeholder. Fixed height so picking
/// or removing an image never shifts the fields below it.
class _ProductImagePreview extends StatelessWidget {
  const _ProductImagePreview({this.pendingBytes, this.existingUrl});

  final Uint8List? pendingBytes;
  final String? existingUrl;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Fixed finite width: double.infinity here breaks AlertDialog's
    // intrinsic-width measurement. The dialog constraints clamp it on
    // narrow screens.
    const previewWidth = 400.0;
    final placeholder = Container(
      width: previewWidth,
      height: 140,
      color: scheme.surfaceContainerHighest,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(
            Icons.add_photo_alternate_outlined,
            size: 36,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(height: 6),
          Text(
            'لا توجد صورة',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
    final Widget child;
    if (pendingBytes != null) {
      child = Image.memory(
        pendingBytes!,
        width: previewWidth,
        height: 140,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => placeholder,
      );
    } else if (existingUrl != null && existingUrl!.trim().isNotEmpty) {
      child = Image.network(
        existingUrl!.trim(),
        width: previewWidth,
        height: 140,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => placeholder,
        loadingBuilder: (context, image, loadingProgress) =>
            loadingProgress == null ? image : placeholder,
      );
    } else {
      child = placeholder;
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(width: previewWidth, height: 140, child: child),
    );
  }
}
