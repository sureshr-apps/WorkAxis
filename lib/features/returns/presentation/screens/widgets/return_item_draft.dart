import 'package:flutter/material.dart';
import 'package:workaxis/features/returns/domain/models/return_item.dart';

/// Interactive draft model for an individual item row being returned from a bill.
class ReturnItemDraft {
  final TextEditingController productController;
  final TextEditingController quantityController;
  final TextEditingController priceController;
  final TextEditingController remarksController;
  ReturnReason reason;
  String unit;
  String? productError;
  String? quantityError;
  String? priceError;

  ReturnItemDraft({
    String product = '',
    String quantity = '1',
    String price = '',
    this.reason = ReturnReason.damaged,
    this.unit = 'kg',
    String remarks = '',
  }) : productController = TextEditingController(text: product),
       quantityController = TextEditingController(text: quantity),
       priceController = TextEditingController(text: price),
       remarksController = TextEditingController(text: remarks);

  void dispose() {
    productController.dispose();
    quantityController.dispose();
    priceController.dispose();
    remarksController.dispose();
  }
}
