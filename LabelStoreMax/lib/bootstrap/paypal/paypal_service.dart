import 'package:nylo_framework/nylo_framework.dart';
import 'package:woosignal/woosignal.dart';

/// PayPal checkout, through WooSignal.
///
/// WooSignal creates and executes the payment with the PayPal client ID and
/// secret saved for your store on woosignal.com. The PayPal secret is a
/// server-side credential, so it is never put in the app, where anyone could
/// extract it from a build.
class PaypalServices {
  /// Creates a PayPal payment for [transactions].
  ///
  /// On success the map has the `paymentId`, the PayPal `approvalUrl` to open
  /// for the buyer, and the `returnUrl` and `cancelUrl` PayPal sends them to
  /// afterwards.
  Future<Map> createPaypalPayment(List<Map<String, dynamic>> transactions,
      {String? note}) async {
    PayPalCheckoutResponse response = await WooSignal.instance
        .payPalCreatePayment(transactions: transactions, noteToPayer: note);

    if (!response.isSuccessful ||
        response.paymentId == null ||
        response.approvalUrl == null ||
        response.returnUrl == null ||
        response.cancelUrl == null) {
      NyLogger.error(
          "PayPal createPaypalPayment failed (${response.status}): ${response.message}");
      return {
        'error': true,
        'message': "Payment Failed.",
        'status': response.status,
      };
    }

    return {
      'error': false,
      'paymentId': response.paymentId,
      'approvalUrl': response.approvalUrl,
      'returnUrl': response.returnUrl,
      'cancelUrl': response.cancelUrl,
    };
  }

  /// Executes the payment [paymentId] the buyer [payerId] approved.
  ///
  /// On success `data` is PayPal's executed payment and `saleId` the sale to
  /// send as the order's transaction id.
  Future<Map> executePayment(String paymentId, String payerId) async {
    PayPalCheckoutResponse response = await WooSignal.instance
        .payPalExecutePayment(paymentId: paymentId, payerId: payerId);

    if (!response.isSuccessful) {
      // Payment CAPTURE path. If this fails the buyer may already have approved
      // the payment, so the log is the only record tying the attempt to a payer.
      NyLogger.error(
          "PayPal executePayment failed for paymentId=$paymentId payerId=$payerId "
          "(${response.status}): ${response.message}");

      // 'message' must stay a String: it is rendered to the user.
      return {
        'error': true,
        'message': "Payment Failed.",
        'status': response.status,
        'data': null,
      };
    }

    return {
      'error': false,
      'message': "Success",
      'data': response.payment,
      'saleId': response.saleId,
    };
  }
}
