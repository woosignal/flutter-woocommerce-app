import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nylo_framework/nylo_framework.dart';
import 'package:flutter_app/app/models/checkout_session.dart';
import 'package:flutter_app/app/models/payment_type.dart';
import 'package:flutter_app/app/providers/payments/paypal_pay.dart';
import 'package:flutter_app/bootstrap/app_helper.dart';
import 'package:flutter_app/bootstrap/helpers.dart';
import 'package:flutter_app/bootstrap/data/order_wc.dart';
import 'package:flutter_app/bootstrap/paypal/paypal_service.dart';
import 'package:flutter_app/config/payment_gateways.dart';
import 'package:woosignal/woosignal.dart';
import 'package:flutter_app/bootstrap/env.g.dart';
import 'support/boot_test_app.dart';
import 'support/fixtures.dart';

/// Payment tests.
///
/// The gateway list, the mapping from a gateway name to the id WooCommerce
/// records, and the two PayPal requests. The app asks WooSignal to create and
/// execute PayPal payments (WooSignal holds the store's PayPal secret), and
/// nothing here leaves the process: WooSignal's replies are stubbed on the
/// SDK's Dio client.
void main() {
  NyTest.init();

  nySetUpAll(() async {
    await bootTestApp();
  });

  nySetUp(() async {
    seedAppConfig();
    resetCheckoutSession();
    await clearCart();
  });

  /// A PayPal service whose requests to WooSignal are answered by
  /// [responder] instead of going out.
  PaypalServices paypalWith(
      Future<ResponseBody> Function(RequestOptions options) responder) {
    Dio dio = WooSignal.instance.apiProvider.dio;
    HttpClientAdapter original = dio.httpClientAdapter;
    dio.httpClientAdapter = _StubAdapter(responder);
    addTearDown(() => dio.httpClientAdapter = original);
    return PaypalServices();
  }

  /// A JSON body, as WooSignal would send it.
  ResponseBody jsonBody(Object data, {int statusCode = 200}) =>
      ResponseBody.fromString(jsonEncode(data), statusCode,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType]
          });

  nyGroup('the gateway list', () {
    nyTest('ships the three gateways the template supports', () async {
      expect(paymentTypeList.map((paymentType) => paymentType.name).toList(),
          ["Stripe", "CashOnDelivery", "PayPal"]);
    });

    nyTest('each one carries an id, a description and an icon', () async {
      for (PaymentType paymentType in paymentTypeList) {
        expect(paymentType.id, isPositive);
        expect(paymentType.desc, isNotEmpty);
        expect(paymentType.assetImage, isNotEmpty);
        expect(paymentType.pay, isNotNull);
      }
    });

    nyTest('the ids are unique, since the checkout picks by id', () async {
      List<int> ids =
          paymentTypeList.map((paymentType) => paymentType.id).toList();

      expect(ids.toSet().length, ids.length);
    });
  });

  nyGroup('gateway ids on the order', () {
    nyTest('every shipped gateway maps to a real WooCommerce id', () async {
      seedCheckoutSession();

      Map<String, String> expected = {
        "Stripe": "stripe",
        "CashOnDelivery": "cod",
        "PayPal": "paypal",
      };

      for (MapEntry<String, String> entry in expected.entries) {
        CheckoutSession.getInstance.paymentType = PaymentType(
            id: 1, name: entry.key, desc: "", assetImage: "", pay: () {});

        OrderWC orderWC = await buildOrderWC();

        expect(orderWC.paymentMethod, entry.value);
      }
    });

    nyTest('the gateways in the list all map to something real', () async {
      // A gateway in the picker whose name is not in the map would post an
      // unregistered id, which WooCommerce cannot attribute or refund.
      seedCheckoutSession();

      for (PaymentType paymentType in paymentTypeList) {
        CheckoutSession.getInstance.paymentType = paymentType;

        OrderWC orderWC = await buildOrderWC();

        expect(["stripe", "cod", "paypal"],
            contains(orderWC.paymentMethod),
            reason: '"${paymentType.name}" must map to a WooCommerce '
                'gateway id');
      }
    });
  });

  nyGroup('Razorpay', () {
    nyTest('is not offered, even if the store config still mentions it',
        () async {
      // Older WooSignal backends still send `razorpay_active`.
      AppHelper.instance.appConfig = WooSignalApp.fromJson({
        "banner_images": [],
        "stripe_enabled": 1,
        "paypal_enabled": 1,
        "cod_enabled": 1,
        "razorpay_active": 1,
      });

      List<String?> names =
          (await getPaymentTypes()).map((type) => type?.name).toList();

      expect(names, ["Stripe", "PayPal", "CashOnDelivery"]);
      expect(paymentTypeList.map((type) => type.name),
          isNot(contains("RazorPay")));
    });
  });

  nyGroup('the PayPal transaction id', () {
    // WooSignal verifies this id with PayPal before it marks the order paid.

    nyTest('is the sale id WooSignal hands back, when there is one', () async {
      expect(
          payPalTransactionId({
            'saleId': "5TY12345AB678901C",
            'data': {'id': "PAYID-TEST"}
          }),
          "5TY12345AB678901C");
    });

    nyTest('is the sale id from the executed payment', () async {
      expect(
          payPalTransactionId({
            'error': false,
            'data': {
              'id': "PAYID-TEST",
              'transactions': [
                {
                  'related_resources': [
                    {
                      'sale': {'id': "5TY12345AB678901C", 'state': "completed"}
                    }
                  ]
                }
              ]
            }
          }),
          "5TY12345AB678901C");
    });

    nyTest('falls back to the payment id when there is no sale', () async {
      expect(
          payPalTransactionId({
            'data': {
              'id': "PAYID-TEST",
              'transactions': [
                {'related_resources': []}
              ]
            }
          }),
          "PAYID-TEST");
    });

    nyTest('is null when the response has no data', () async {
      expect(payPalTransactionId({'data': null}), isNull);
      expect(payPalTransactionId({}), isNull);
    });

    nyTest('ends up on the order as the transaction id', () async {
      seedCheckoutSession();
      CheckoutSession.getInstance.paymentType = paymentTypeList
          .firstWhere((paymentType) => paymentType.name == "PayPal");

      OrderWC orderWC = await buildOrderWC(
          transactionId: payPalTransactionId({
        'data': {
          'transactions': [
            {
              'related_resources': [
                {
                  'sale': {'id': "5TY12345AB678901C"}
                }
              ]
            }
          ]
        }
      }));

      expect(orderWC.paymentMethod, "paypal");
      expect(orderWC.transactionId, "5TY12345AB678901C");
      expect(orderWC.setPaid, isTrue);
    });
  });

  nyGroup('creating a PayPal payment', () {
    nyTest('asks WooSignal, never PayPal, with no PayPal credentials',
        () async {
      late RequestOptions sent;
      Map result = await paypalWith((RequestOptions options) async {
        sent = options;
        return jsonBody({
          'status': "200",
          'result': {
            'payment_id': "PAYID-TEST",
            'approval_url': "https://paypal.test/approve",
            'return_url': "https://api.woosignal.com/v3/paypal/return",
            'cancel_url': "https://api.woosignal.com/v3/paypal/cancel",
          }
        });
      }).createPaypalPayment([
        {
          'amount': {'total': "25.00", 'currency': "GBP"}
        }
      ], note: "Thanks");

      expect(result['error'], isFalse);
      expect(result['paymentId'], "PAYID-TEST");
      expect(result['approvalUrl'], "https://paypal.test/approve");
      expect(result['returnUrl'], "https://api.woosignal.com/v3/paypal/return");
      expect(result['cancelUrl'], "https://api.woosignal.com/v3/paypal/cancel");

      expect(sent.uri.host, "api.woosignal.com");
      expect(sent.uri.path, "/v3/paypal/payment");
      expect(sent.headers['Authorization'], startsWith("Bearer "));
      expect(jsonDecode((sent.data as Map)['data'] as String), {
        'transactions': [
          {
            'amount': {'total': "25.00", 'currency': "GBP"}
          }
        ],
        'note_to_payer': "Thanks",
      });
    });

    nyTest('reports a refusal from WooSignal without leaking it', () async {
      Map result = await paypalWith((_) async => jsonBody({
            'status': "paypal_disabled",
            'message': "PayPal is not enabled for this store"
          }, statusCode: 403))
          .createPaypalPayment([
        {'amount': {}}
      ]);

      expect(result['error'], isTrue);
      expect(result['message'], "Payment Failed.");
      expect(result['status'], "paypal_disabled");
    });

    nyTest('reports a payment WooSignal created without an approval link',
        () async {
      Map result = await paypalWith(
              (_) async => jsonBody({'status': "200", 'result': {}}))
          .createPaypalPayment([
        {'amount': {}}
      ]);

      expect(result['error'], isTrue);
    });

    nyTest('an unreachable WooSignal is an error, not a crash', () async {
      Map result = await paypalWith((_) async => throw StateError("offline"))
          .createPaypalPayment([
        {'amount': {}}
      ]);

      expect(result['error'], isTrue);
      expect(result['message'], "Payment Failed.");
    });
  });

  nyGroup('capturing a PayPal payment', () {
    nyTest('hands back the executed payment and its sale id', () async {
      late RequestOptions sent;
      Map result = await paypalWith((RequestOptions options) async {
        sent = options;
        return jsonBody({
          'status': "200",
          'result': {
            'sale_id': "5TY12345AB678901C",
            'payment': {'id': "PAYID-TEST", 'state': "approved"}
          }
        });
      }).executePayment("PAYID-TEST", "PAYER1");

      expect(result['error'], isFalse);
      expect(result['message'], "Success");
      expect(result['data']['state'], "approved");
      expect(result['saleId'], "5TY12345AB678901C");
      expect(payPalTransactionId(result), "5TY12345AB678901C");

      expect(sent.uri.path, "/v3/paypal/payment/PAYID-TEST/execute");
      expect(jsonDecode((sent.data as Map)['data'] as String),
          {'payer_id': "PAYER1"});
    });

    nyTest('reports a refused capture', () async {
      Map result = await paypalWith((_) async => jsonBody({
            'status': "paypal_error",
            'message': "Payer has not approved payment"
          }, statusCode: 502))
          .executePayment("PAYID-TEST", "PAYER1");

      expect(result['error'], isTrue);
      expect(result['message'], "Payment Failed.");
      expect(result['data'], isNull);
    });

    nyTest('never puts a raw exception in the message the customer reads',
        () async {
      Map result = await paypalWith((_) async => throw StateError("boom"))
          .executePayment("PAYID-TEST", "PAYER1");

      expect(result['error'], isTrue);
      expect(result['message'], "Payment Failed.");
      expect(result['message'], isNot(contains("Exception")));
    });
  });

  nyGroup('the PayPal credentials', () {
    nyTest('are not in the app at all', () async {
      // Anything in .env is compiled into the app. The PayPal secret lives on
      // WooSignal, which makes the PayPal calls.
      expect(Env.containsKey('PAYPAL_SECRET_KEY'), isFalse);
      expect(Env.containsKey('PAYPAL_CLIENT_ID'), isFalse);
    });
  });
}

/// A Dio adapter that answers from a callback instead of the network.
class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.responder);

  final Future<ResponseBody> Function(RequestOptions options) responder;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions options,
          Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      responder(options);
}
