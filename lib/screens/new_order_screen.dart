import 'package:flutter/material.dart';

import '../app_navigation.dart';
import '../app_state.dart';
import '../config.dart';
import '../diagnostics.dart';
import '../customer_form.dart';
import '../digit_style.dart';
import '../models.dart';
import '../utils.dart';
import '../widgets.dart';
import 'products_screen.dart';

class _DuplicateResolution {
  const _DuplicateResolution({this.customer, this.editName = false});

  final Customer? customer;
  final bool editName;
}

class NewOrderScreen extends StatefulWidget {
  const NewOrderScreen({
    super.key,
    this.customer,
    this.order,
    this.initialItems = const <OrderItem>[],
  });

  /// A customer selected before opening the invoice.
  final Customer? customer;

  /// Non-null when this screen edits an existing invoice.
  final OrderRow? order;

  /// Server-loaded snapshots used to initialize the edit cart.
  final List<OrderItem> initialItems;

  @override
  State<NewOrderScreen> createState() => _NewOrderScreenState();
}

class _NewOrderScreenState extends State<NewOrderScreen> {
  final TextEditingController _customer = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _location = TextEditingController();
  final TextEditingController _notes = TextEditingController();
  final TextEditingController _search = TextEditingController();
  final FocusNode _customerFocus = FocusNode();

  final List<CartItem> _cart = <CartItem>[];
  Customer? _selectedCustomer;
  bool _updatingCustomerFields = false;
  bool _saving = false;
  bool _checkingCustomer = false;
  bool _productsVisible = false;

  @override
  void initState() {
    super.initState();
    final app = AppState.instance;
    Customer? initialCustomer = widget.customer;
    if (initialCustomer == null && widget.order?.customerId != null) {
      for (final customer in app.customers) {
        if (customer.id == widget.order!.customerId) {
          initialCustomer = customer;
          break;
        }
      }
      // Keep an existing invoice linked even if the customer row is not
      // available to this account. The server still resolves the real row by
      // UUID; the snapshot merely keeps the form read-only and unchanged.
      initialCustomer ??= Customer(
        id: widget.order!.customerId!,
        name: widget.order!.customerName,
        phone: widget.order!.customerPhone,
        location: widget.order!.customerLocation,
      );
    }
    _selectedCustomer = initialCustomer;
    final order = widget.order;
    _customer.text = initialCustomer?.name ?? order?.customerName ?? '';
    _phone.text = initialCustomer?.phone ?? order?.customerPhone ?? '';
    _location.text =
        initialCustomer?.location ?? order?.customerLocation ?? '';
    _notes.text = order?.notes ?? '';

    for (final item in widget.initialItems) {
      Product? product;
      for (final candidate in app.products) {
        if (candidate.id == item.productId) {
          product = candidate;
          break;
        }
      }
      // Keep historical snapshots visible, but mark missing catalogue rows as
      // invalid so they must be reselected or removed before saving.
      product ??= Product(
        id: '',
        name: item.productName,
        price: item.unitPrice,
        stock: 0,
        isActive: false,
      );
      _cart.add(CartItem(product: product, quantity: item.quantity));
    }
    _customer.addListener(_onCustomerNameChanged);
    _customerFocus.addListener(_onCustomerFocusChanged);
  }

  @override
  void dispose() {
    _customer.removeListener(_onCustomerNameChanged);
    _customerFocus.removeListener(_onCustomerFocusChanged);
    _customer.dispose();
    _phone.dispose();
    _location.dispose();
    _notes.dispose();
    _search.dispose();
    _customerFocus.dispose();
    super.dispose();
  }

  void _onCustomerNameChanged() {
    if (_updatingCustomerFields || _selectedCustomer == null) return;
    if (_customer.text == _selectedCustomer!.name) return;
    // A name edit is a new identity request, never an edit of the selected
    // customer's master row. Keep phone/location so no form input is lost.
    setState(() => _selectedCustomer = null);
  }

  void _onCustomerFocusChanged() {
    if (mounted) setState(() {});
  }

  void _selectCustomer(Customer customer) {
    _updatingCustomerFields = true;
    try {
      setState(() {
        _selectedCustomer = customer;
        _customer.text = customer.name;
        _phone.text = customer.phone;
        _location.text = customer.location;
      });
    } finally {
      _updatingCustomerFields = false;
    }
    _customer.selection = TextSelection.collapsed(
      offset: _customer.text.length,
    );
  }

  void _clearCustomerSelection() {
    setState(() => _selectedCustomer = null);
    _customerFocus.requestFocus();
  }

  String _customerSubtitle(Customer customer) {
    final app = AppState.instance;
    final phone = customer.phone.isEmpty
        ? 'الهاتف: غير مسجل'
        : 'الهاتف: ${app.textWithDigits(customer.phone)}';
    final location = customer.location.isEmpty
        ? 'الموقع: غير مسجل'
        : 'الموقع: ${customer.location}';
    final shortId = customer.id.length > 8
        ? customer.id.substring(0, 8)
        : customer.id;
    final created = customer.createdAt == null
        ? ''
        : ' • ${app.dateTimeText(customer.createdAt)}';
    return '$phone • $location\nمعرّف: $shortId$created';
  }

  Future<void> _chooseCustomer() async {
    final app = AppState.instance;
    final selected = await showDialog<Customer>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('اختيار زبون موجود'),
        content: SizedBox(
          width: 480,
          height: 420,
          child: app.customers.isEmpty
              ? const Center(child: Text('لا يوجد زبائن محفوظة'))
              : ListView.builder(
                  itemCount: app.customers.length,
                  itemBuilder: (context, index) {
                    final customer = app.customers[index];
                    return ListTile(
                      key: ValueKey<String>('customer-picker-${customer.id}'),
                      leading: const CircleAvatar(
                        child: Icon(Icons.person),
                      ),
                      title: Text(customer.name),
                      subtitle: Text(_customerSubtitle(customer)),
                      onTap: () => Navigator.of(dialogContext).pop(customer),
                    );
                  },
                ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('إلغاء'),
          ),
        ],
      ),
    );
    if (selected != null && mounted) _selectCustomer(selected);
  }

  Future<void> _addCustomer() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const CustomerFormDialog(),
    );
    if (name == null || !mounted) return;
    final app = AppState.instance;
    await app.refreshAll();
    if (!mounted) return;
    final matches = customerNameMatches(app.customers, name);
    if (matches.length == 1) {
      _selectCustomer(matches.single);
      return;
    }
    if (matches.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('توجد نسخ مكررة. اختر الزبون المطلوب من الاقتراحات.'),
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تعذّر تحميل الزبون الجديد')),
    );
  }

  List<Customer> _customerSuggestions(String value) {
    final query = customerNameKey(value);
    if (query.isEmpty) return <Customer>[];
    final app = AppState.instance;
    final exact = customerNameMatches(app.customers, value);
    final partial = app.customers
        .where((customer) {
          if (exact.contains(customer)) return false;
          return customerNameKey(customer.name).contains(query);
        })
        .take(20)
        .toList();
    return <Customer>[...exact, ...partial];
  }

  Future<List<Customer>?> _matchesForSave(String name) async {
    final app = AppState.instance;
    final cached = customerNameMatches(app.customers, name);
    // A local/widget state has no authenticated session. In the real app an
    // authenticated lookup refreshes the cache and catches another device's
    // newly inserted row before any invoice-creation call is made.
    if (app.authUser == null) return cached;
    try {
      final fresh = await app.findCustomerMatches(name);
      // If the cache knows a match but the fresh read does not, stay on the
      // safe side and ask for an explicit identity decision. The server remains
      // authoritative if the cached row was actually deleted.
      return fresh.isEmpty ? cached : fresh;
    } catch (e) {
      logAppError('customers.lookup', e);
      // Cached matches are still safe to present when the lookup is
      // unavailable: they never result in an automatic invoice creation.
      if (cached.isNotEmpty) return cached;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(errorText(e))),
        );
      }
      return null;
    }
  }

  Future<void> _showDuplicateResolution(List<Customer> matches) async {
    if (matches.isEmpty || !mounted) return;
    // Never preselect one of several historical duplicates. A single exact
    // match can be confirmed directly by the explicit primary action.
    Customer? chosen = matches.length == 1 ? matches.single : null;
    final resolution = await showModalBottomSheet<_DuplicateResolution>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          key: const ValueKey<String>('duplicate-resolution-sheet'),
          child: Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 20,
              bottom: 20 + MediaQuery.of(context).viewInsets.bottom,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    'الاسم موجود',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'اختر زبوناً موجوداً، أو عدّل الاسم لإنشاء زبون جديد.',
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final customer = matches[index];
                        final selected = chosen?.id == customer.id;
                        return ListTile(
                          key: ValueKey<String>(
                            'duplicate-customer-${customer.id}',
                          ),
                          selected: selected,
                          title: Text(customer.name),
                          subtitle: Text(_customerSubtitle(customer)),
                          trailing: selected
                              ? const Icon(Icons.check_circle)
                              : null,
                          onTap: () => setSheetState(() {
                            chosen = customer;
                          }),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: chosen == null
                        ? null
                        : () => Navigator.of(sheetContext).pop(
                              _DuplicateResolution(customer: chosen),
                            ),
                    child: const Text('إضافة الفاتورة للزبون الموجود'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(sheetContext).pop(
                      const _DuplicateResolution(editName: true),
                    ),
                    child: const Text('تعديل الاسم لإنشاء زبون جديد'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted || resolution == null) return;
    if (resolution.editName) {
      _clearCustomerSelection();
      return;
    }
    final customer = resolution.customer;
    if (customer == null) return;
    _selectCustomer(customer);
    await _save();
  }

  int _availableStock(Product product) =>
      availableStockForEdit(product, widget.initialItems);

  int _quantityInCart(String productId) {
    var quantity = 0;
    for (final item in _cart) {
      if (item.product.id == productId) quantity += item.quantity;
    }
    return quantity;
  }

  String _stockLabel(Product product) {
    final stock = _availableStock(product);
    return stock > 0
        ? 'المخزون: ${AppState.instance.numberText(stock)}'
        : 'نفد المخزون';
  }

  void _increment(CartItem item) {
    final available = _availableStock(item.product);
    if (_quantityInCart(item.product.id) >= available) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'المخزون المتاح من ${item.product.name}: ${AppState.instance.numberText(available)}',
          ),
        ),
      );
      return;
    }
    setState(() => item.quantity++);
  }

  bool _add(Product product, {int quantity = 1}) {
    if (quantity < 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('الكمية يجب أن تكون أكبر من صفر')),
      );
      return false;
    }
    final index = _cart.indexWhere(
      (item) => item.product.id == product.id,
    );
    final available = _availableStock(product);
    final current = _quantityInCart(product.id);
    if (available < 1 || current + quantity > available) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'المخزون المتاح من ${product.name}: ${AppState.instance.numberText(available)}',
          ),
        ),
      );
      return false;
    }
    setState(() {
      if (index < 0) {
        _cart.add(CartItem(product: product, quantity: quantity));
      } else {
        _cart[index].quantity += quantity;
      }
    });
    return true;
  }

  void _dec(CartItem item) {
    setState(() {
      if (item.quantity <= 1) {
        _cart.remove(item);
      } else {
        item.quantity--;
      }
    });
  }

  Future<void> _showQuantitySheet(Product product) async {
    final app = AppState.instance;
    final quantity = TextEditingController(text: app.numberText(1));
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          void change(int value) {
            final next = (parseInteger(quantity.text) ?? 1) + value;
            quantity.text = app.numberText(next < 1 ? 1 : next);
            setSheetState(() {});
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: 20 + MediaQuery.of(context).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  ProductImageHero(imageUrl: product.imageUrl),
                  Text(
                    product.name,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'المخزون المتاح: ${app.numberText(_availableStock(product))}',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      IconButton(
                        tooltip: 'تقليل الكمية',
                        onPressed: () => change(-1),
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      SizedBox(
                        width: 90,
                        child: TextField(
                          controller: quantity,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          decoration: const InputDecoration(
                            labelText: 'الكمية',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'زيادة الكمية',
                        onPressed: () => change(1),
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () {
                      final value = parseInteger(quantity.text) ?? 0;
                      if (_add(product, quantity: value)) {
                        Navigator.of(sheetContext).pop();
                      }
                    },
                    icon: const Icon(Icons.add_shopping_cart),
                    label: const Text('إضافة إلى الفاتورة'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    quantity.dispose();
  }

  Future<void> _addNewProduct() async {
    final app = AppState.instance;
    if (!app.can(kPermManageProducts)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تحتاج صلاحية إدارة المواد لإضافة مادة جديدة.'),
        ),
      );
      return;
    }
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => const ProductFormDialog(),
    );
    if (saved == true && mounted) {
      setState(() => _productsVisible = true);
    }
  }

  num get _total => _cart.fold<num>(0, (sum, item) => sum + item.lineTotal);

  Future<void> _save() async {
    if (_saving || _checkingCustomer) return;
    if (_customer.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل اسم الزبون')),
      );
      return;
    }
    final app = AppState.instance;
    final editing = widget.order;

    // A new invoice with no selected UUID must resolve the name first. In
    // particular, never call create_order_v2 for a known duplicate.
    if (editing == null && _selectedCustomer == null) {
      final requestedName = _customer.text;
      setState(() => _checkingCustomer = true);
      List<Customer>? matches;
      try {
        matches = await _matchesForSave(requestedName);
      } finally {
        if (mounted) setState(() => _checkingCustomer = false);
      }
      if (!mounted || matches == null) return;
      // Do not apply a stale lookup result after the user has changed the
      // name or explicitly selected a customer while the read was running.
      if (_selectedCustomer != null || _customer.text != requestedName) return;
      if (matches.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('الاسم موجود')),
        );
        await _showDuplicateResolution(matches);
        return;
      }
    }

    if (_cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أضف مادة واحدة على الأقل')),
      );
      return;
    }
    for (final item in _cart) {
      if (!item.isValid) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('بعض المواد محذوفة. أعد اختيارها أو احذفها.'),
          ),
        );
        return;
      }
    }

    setState(() => _saving = true);
    final error = editing == null
        ? await app.createOrder(
            customerName: _customer.text,
            phone: _phone.text,
            location: _location.text,
            notes: _notes.text,
            items: List<CartItem>.from(_cart),
            customerId: _selectedCustomer?.id,
          )
        : await app.updateOrder(
            orderId: editing.id,
            customerName: _customer.text,
            phone: _phone.text,
            location: _location.text,
            notes: _notes.text,
            items: List<CartItem>.from(_cart),
            customerId: _selectedCustomer?.id,
          );
    if (!mounted) return;
    setState(() => _saving = false);
    if (error != null) {
      // The server can win a concurrent insert race after the read-only
      // lookup. Resolve that error without discarding any form/cart state.
      if (error == 'الاسم موجود' && _selectedCustomer == null) {
        final requestedName = _customer.text;
        final matches = await _matchesForSave(requestedName);
        if (!mounted) return;
        if (matches != null &&
            matches.isNotEmpty &&
            _customer.text == requestedName) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('الاسم موجود')),
          );
          await _showDuplicateResolution(matches);
          return;
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error)),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          editing == null
              ? 'تم حفظ الفاتورة وإرسال إشعار للحساب الرئيسي'
              : 'تم تعديل الفاتورة',
        ),
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    final scheme = Theme.of(context).colorScheme;
    final q = normalize(_search.text);
    final showProducts = _productsVisible || q.isNotEmpty;
    final products = app.products
        .where((product) => product.isActive)
        .where((product) =>
            q.isEmpty || normalize(product.name).contains(q))
        .toList();
    final editing = widget.order;
    final canManageProducts = app.can(kPermManageProducts);
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: AppPageAppBar(
        title: Text(
          editing == null
              ? 'فاتورة طلب جديدة'
              : 'تعديل الفاتورة #${app.numberText(editing.orderNumber)}',
        ),
      ),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            if (editing != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'الحالة: ${statusLabel(editing.status)} — تغيير الحالة متاح للحساب الرئيسي أو كامل الصلاحيات فقط.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
            OutlinedButton.icon(
              onPressed: _chooseCustomer,
              icon: const Icon(Icons.person_search),
              label: Text(
                _selectedCustomer == null
                    ? 'اختيار زبون موجود'
                    : 'تغيير الزبون المحدد',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _addCustomer,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('إضافة زبون جديد'),
            ),
            if (_selectedCustomer != null) ...<Widget>[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _clearCustomerSelection,
                icon: const Icon(Icons.edit_note),
                label: const Text('إدخال بيانات زبون يدوياً'),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'الزبون مرتبط بمعرّفه؛ تعديل الاسم يلغي الربط ولا يعدّل بيانات الزبون.',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
            const SizedBox(height: 8),
            TextField(
              controller: _customer,
              focusNode: _customerFocus,
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'اسم الزبون *',
                prefixIcon: const Icon(Icons.person),
                border: const OutlineInputBorder(),
                helperText: _selectedCustomer == null
                    ? 'اكتب اسم الزبون لعرض الاقتراحات'
                    : 'تعديل الاسم يعني إدخال زبون جديد',
              ),
            ),
            if (_customerFocus.hasFocus &&
                _selectedCustomer == null &&
                customerNameKey(_customer.text).isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Card(
                key: const ValueKey<String>('customer-autocomplete'),
                elevation: 0,
                color: scheme.surfaceContainerHighest,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (final customer in _customerSuggestions(_customer.text))
                      ListTile(
                        key: ValueKey<String>(
                          'customer-suggestion-${customer.id}',
                        ),
                        title: Text(customer.name),
                        subtitle: Text(_customerSubtitle(customer)),
                        onTap: () {
                          _selectCustomer(customer);
                          _customerFocus.unfocus();
                        },
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _phone,
              readOnly: _selectedCustomer != null,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'رقم الهاتف',
                prefixIcon: Icon(Icons.phone),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _location,
              readOnly: _selectedCustomer != null,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'الموقع',
                prefixIcon: Icon(Icons.location_on),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notes,
              decoration: const InputDecoration(
                labelText: 'ملاحظات',
                prefixIcon: Icon(Icons.note),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'اكتب اسم مادة للبحث',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => setState(() {
                if (showProducts) {
                  _search.clear();
                  _productsVisible = false;
                } else {
                  _productsVisible = true;
                }
              }),
              icon: Icon(showProducts ? Icons.expand_less : Icons.inventory_2),
              label: Text(showProducts ? 'إخفاء المواد' : 'المواد'),
            ),
            if (canManageProducts) ...<Widget>[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _addNewProduct,
                icon: const Icon(Icons.add),
                label: const Text('إضافة مادة جديدة أثناء الفاتورة'),
              ),
            ],
            if (showProducts) ...<Widget>[
              const SizedBox(height: 10),
              if (products.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('لا توجد مواد مطابقة — يمكنك إضافة مادة جديدة'),
                )
              else
                for (final product in products)
                  Card(
                    key: ValueKey<String>('product-option-${product.id}'),
                    elevation: 0,
                    color: scheme.surfaceContainerHighest,
                    child: ListTile(
                      leading: ProductThumbnail(
                        imageUrl: product.imageUrl,
                        size: 48,
                      ),
                      title: Text(product.name),
                      subtitle: Text(
                        app.pricesEnabled
                            ? '${app.moneyText(product.price)} د.ع / ${product.unit}'
                                ' • ${_stockLabel(product)}'
                            : '${product.unit} • ${_stockLabel(product)}',
                      ),
                      onTap: () => _showQuantitySheet(product),
                      trailing: IconButton(
                        tooltip: 'اختيار الكمية',
                        icon: const Icon(Icons.add_circle),
                        color: scheme.primary,
                        onPressed: () => _showQuantitySheet(product),
                      ),
                    ),
                  ),
            ] else ...<Widget>[
              const SizedBox(height: 8),
              const Text(
                'المواد مخفية. اكتب اسم المادة أو اضغط «المواد» لعرضها.',
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 18),
            if (_cart.isNotEmpty) ...<Widget>[
              Text(
                'قائمة الطلب (${app.numberText(_cart.length)} مادة)',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              for (final item in _cart)
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerHighest,
                  child: ListTile(
                    leading: ProductThumbnail(
                      imageUrl: item.product.imageUrl,
                      size: 40,
                    ),
                    title: Text(item.product.name),
                    subtitle: Text(
                      !item.isValid
                          ? 'مادة محذوفة — أعد اختيارها أو احذفها'
                          : app.pricesEnabled
                              ? '${app.moneyText(item.product.price)} × ${app.numberText(item.quantity)} = ${app.moneyText(item.lineTotal)}'
                              : '${app.numberText(item.quantity)} ${item.product.unit}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        IconButton(
                          tooltip: 'تقليل الكمية',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => _dec(item),
                        ),
                        Text(
                          app.numberText(item.quantity),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        IconButton(
                          tooltip: 'زيادة الكمية',
                          icon: const Icon(Icons.add_circle_outline),
                          onPressed: item.isValid ? () => _increment(item) : null,
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              if (app.pricesEnabled)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      const Text(
                        'المجموع',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      Text(
                        '${app.moneyText(_total)} د.ع',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 16),
            ],
            FilledButton.icon(
              onPressed: _saving || _checkingCustomer ? null : _save,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              icon: _saving || _checkingCustomer
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save),
              label: Text(
                editing == null ? 'حفظ الفاتورة وإرسال إشعار' : 'حفظ تعديل الفاتورة',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
