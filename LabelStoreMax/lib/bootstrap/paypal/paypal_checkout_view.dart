import 'package:flutter/material.dart';
import '/bootstrap/paypal/paypal_service.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Takes the buyer through PayPal in a web view.
///
/// WooSignal creates the payment, PayPal shows the buyer the approval page,
/// and when PayPal sends them to the return URL WooSignal executes it. The
/// app never holds PayPal credentials.
class PaypalCheckoutView extends StatefulWidget {
  final Function onSuccess, onCancel, onError;
  final String? note;

  final Widget? loadingIndicator;
  final List<Map<String, dynamic>> transactions;
  final PaypalServices? services;
  const PaypalCheckoutView({
    super.key,
    required this.onSuccess,
    required this.onError,
    required this.onCancel,
    required this.transactions,
    this.note = '',
    this.loadingIndicator,
    this.services,
  });

  @override
  State<StatefulWidget> createState() {
    return PaypalCheckoutViewState();
  }
}

class PaypalCheckoutViewState extends State<PaypalCheckoutView> {
  String? checkoutUrl;
  String paymentId = '';
  String returnURL = '';
  String cancelURL = '';
  bool executing = false;
  late PaypalServices services;
  double progress = 0;

  late InAppWebViewController webView;

  @override
  void initState() {
    services = widget.services ?? PaypalServices();

    super.initState();
    Future.delayed(Duration.zero, () async {
      try {
        final Map res = await services.createPaypalPayment(
            widget.transactions,
            note: widget.note);

        if (res['error'] == false) {
          setState(() {
            checkoutUrl = res["approvalUrl"];
            paymentId = res["paymentId"];
            returnURL = res["returnUrl"];
            cancelURL = res["cancelUrl"];
          });
        } else {
          widget.onError(res);
        }
      } catch (e) {
        widget.onError(e);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (checkoutUrl != null) {
      return Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          title: const Text(
            "Paypal Payment",
          ),
        ),
        body: Stack(
          children: <Widget>[
            InAppWebView(
              shouldOverrideUrlLoading: (controller, navigationAction) async {
                final WebUri? url = navigationAction.request.url;

                if (url.toString().startsWith(returnURL)) {
                  exceutePayment(url, context);
                  return NavigationActionPolicy.CANCEL;
                }
                if (url.toString().startsWith(cancelURL)) {
                  return NavigationActionPolicy.CANCEL;
                } else {
                  return NavigationActionPolicy.ALLOW;
                }
              },
              initialUrlRequest:
                  URLRequest(url: WebUri.uri(Uri.parse(checkoutUrl!))),
              initialSettings: InAppWebViewSettings(
                useShouldOverrideUrlLoading: true,
              ),
              onWebViewCreated: (InAppWebViewController controller) {
                webView = controller;
              },
              onCloseWindow: (InAppWebViewController controller) {
                widget.onCancel();
              },
              onProgressChanged:
                  (InAppWebViewController controller, int progress) {
                setState(() {
                  this.progress = progress / 100;
                });
              },
            ),
            progress < 1
                ? SizedBox(
                    height: 3,
                    child: LinearProgressIndicator(
                      value: progress,
                    ),
                  )
                : const SizedBox(),
          ],
        ),
      );
    } else {
      return Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          title: const Text(
            "Paypal Payment",
          ),
        ),
        body: Center(
            child:
                widget.loadingIndicator ?? const CircularProgressIndicator()),
      );
    }
  }

  void exceutePayment(Uri? url, BuildContext context) {
    // The web view can report the return URL more than once; only execute
    // the payment once.
    if (executing) return;

    final String? payerID = url!.queryParameters['PayerID'];
    if (payerID != null) {
      executing = true;
      services.executePayment(paymentId, payerID).then(
        (id) {
          if (id['error'] == false) {
            widget.onSuccess(id);
          } else {
            widget.onError(id);
          }
        },
      );
    } else {
      widget.onError('Something went wront PayerID == null');
    }
  }
}
