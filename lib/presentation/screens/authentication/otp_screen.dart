import 'package:localbasket_delivery_partner/components/custom_button.dart';
import 'package:localbasket_delivery_partner/components/custom_snackbar.dart';
import 'package:localbasket_delivery_partner/components/otp_input_field.dart';
import 'package:localbasket_delivery_partner/core/constants/api_constants.dart';
import 'package:localbasket_delivery_partner/core/constants/colors.dart';
import 'package:localbasket_delivery_partner/core/constants/img_const.dart';
import 'package:localbasket_delivery_partner/presentation/cubit/authentication/currentcustomer/get/current_customer_cubit.dart';
import 'package:localbasket_delivery_partner/presentation/cubit/authentication/currentcustomer/get/current_customer_state.dart';
import 'package:localbasket_delivery_partner/presentation/cubit/authentication/login/trigger_otp_cubit.dart';
import 'package:localbasket_delivery_partner/presentation/cubit/authentication/login/trigger_otp_state.dart';
import 'package:localbasket_delivery_partner/presentation/cubit/authentication/signin/sigin_cubit.dart';
import 'package:localbasket_delivery_partner/presentation/cubit/authentication/signin/signin_state.dart';
import 'package:localbasket_delivery_partner/presentation/screens/authentication/login_screen.dart';
import 'package:localbasket_delivery_partner/presentation/screens/dashboard/deliveryPartnerDashboard_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:pinput/pinput.dart';
import 'package:google_fonts/google_fonts.dart';

// ignore: must_be_immutable
class OtpScreen extends StatefulWidget {
  final String mobileNumber;
  String otp;
  String fullName;
  String otpValue;

  OtpScreen({
    super.key,
    required this.mobileNumber,
    required this.otp,
    required this.otpValue,
    required this.fullName,
  });

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final TextEditingController otpController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _otpFocusNode = FocusNode();
  bool _hasNavigated = false;
  bool _isLoadingDialogShown = false;

  @override
  void initState() {
    super.initState();
    if (kDebugMode) OtpInputField.logAppSignature();

    _otpFocusNode.addListener(() {
      if (_otpFocusNode.hasFocus) {
        Future.delayed(const Duration(milliseconds: 300), () {
          if (_scrollController.hasClients) {
            _scrollController.animateTo(
              _scrollController.position.maxScrollExtent,
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeInOut,
            );
          }
        });
      }
    });
  }

  /// Returns true when the cubit reports the OTP was re-sent.
  Future<bool> _resendOtp() async {
    final cubit = context.read<TriggerOtpCubit>();
    final before = cubit.state;
    await cubit.resendOtp(context, widget.mobileNumber);
    return cubit.state is ResendOtpLoaded && !identical(cubit.state, before);
  }

  void _navigateBasedOnCustomerStatus(BuildContext context) {
    context.read<CurrentCustomerCubit>().GetCurrentCustomer(context);
  }

  @override
  void dispose() {
    otpController.dispose();
    _scrollController.dispose();
    _otpFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: Colors.white,
      body: MultiBlocListener(
        listeners: [
          BlocListener<SignInCubit, SignInState>(
            listener: (context, state) {
              if (state is SignInLoading) {
                _isLoadingDialogShown = true;
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => const Center(
                    child: CupertinoActivityIndicator(),
                  ),
                );
              } else {
                if (_isLoadingDialogShown &&
                    Navigator.of(context, rootNavigator: true).canPop()) {
                  Navigator.of(context, rootNavigator: true).pop();
                }
                _isLoadingDialogShown = false;
              }

              if (state is SignInLoaded) {
                _navigateBasedOnCustomerStatus(context);
              } else if (state is SignInError) {
                CustomSnackbars.showErrorSnack(
                  context: context,
                  title: "Failed",
                  message:
                      "The OTP you entered is incorrect. Please try again.",
                );
              }
            },
          ),
          BlocListener<TriggerOtpCubit, TriggerOtpState>(
            listener: (context, state) {
              if (state is ResendOtpLoaded) {
                setState(() {
                  widget.otp = state.resendOtp.otp ?? '';
                });
              }
            },
          ),
          BlocListener<CurrentCustomerCubit, CurrentCustomerState>(
            listener: (context, state) {
              if (_hasNavigated) return;

              if (state is CurrentCustomerLoaded) {
                final model = state.currentCustomerModel;
                final roles = model.roles ?? [];
                final hasDeliveryRole =
                    roles.any((r) => r.startsWith(kFulfillmentAgentRole));

                if (hasDeliveryRole) {
                  _hasNavigated = true;
                  Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const DeliveryPartnerDashboard()),
                  );
                } else {
                  CustomSnackbars.showErrorSnack(
                    context: context,
                    title: "Access Denied",
                    message: "Contact Local Basket Admin",
                  );
                }
              } else if (state is CurrentCustomerError) {
                CustomSnackbars.showErrorSnack(
                  context: context,
                  title: "Failed",
                  message: "Something went wrong",
                );
              }
            },
          ),
        ],
        child: Column(
          children: [
            SizedBox(
              height: size.height * 0.5,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Image.asset(
                      delivery,
                      fit: BoxFit.cover,
                    ),
                  ),
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.black.withOpacity(0.6),
                          Colors.transparent,
                        ],
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: EdgeInsets.only(
                  left: 24,
                  right: 24,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 24,
                  top: 30,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "OTP Verification",
                      style: GoogleFonts.poppins(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: AppColor.primaryColor,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            "Sending Otp to +91 ${widget.mobileNumber}",
                            style: GoogleFonts.poppins(
                              fontSize: 14,
                              color: Colors.grey.shade700,
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: () {
                            Navigator.pushReplacement(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => const LoginScreen()),
                            );
                          },
                          child: Text(
                            "Change",
                            style: GoogleFonts.poppins(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: AppColor.primaryColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (widget.otp != 'true') ...[
                      const SizedBox(height: 10),
                      Center(
                        child: Text(
                          widget.otp,
                          style: GoogleFonts.poppins(
                            fontSize: 20,
                            color: Colors.grey,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: AppColor.primaryColor.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppColor.primaryColor.withOpacity(0.2),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: AppColor.primaryColor.withOpacity(0.12),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.phone_in_talk_rounded,
                              size: 16,
                              color: AppColor.primaryColor,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              "You will receive your OTP via SMS.",
                              style: GoogleFonts.poppins(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: Colors.grey.shade800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: OtpInputField(
                        focusNode: _otpFocusNode,
                        controller: otpController,
                        length: 6,
                        // Switch to OtpAutofillMode.smsRetriever once the
                        // backend SMS ends with the app hash (no "Allow"
                        // prompt then). userConsent works with any template.
                        androidAutofillMode: OtpAutofillMode.userConsent,
                        onCompleted: (value) {
                          context.read<SignInCubit>().signIn(
                                context,
                                widget.mobileNumber,
                                value,
                                widget.fullName,
                              );
                        },
                        onResend: _resendOtp,
                        resendTextStyle: GoogleFonts.poppins(
                          fontSize: 13.5,
                          color: Colors.grey.shade700,
                        ),
                        resendActionColor: AppColor.primaryColor,
                        defaultPinTheme: PinTheme(
                          width: 40,
                          height: 40,
                          textStyle: GoogleFonts.poppins(
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            color: AppColor.primaryColor,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColor.primaryColor),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 30),
                    BlocBuilder<SignInCubit, SignInState>(
                      builder: (context, state) {
                        return SizedBox(
                          width: double.infinity,
                          child: CustomButton(
                            buttonText: "Verify & Continue",
                            isLoading: state is SignInLoading,
                            onPressed: () {
                              if (otpController.text.length == 6) {
                                context.read<SignInCubit>().signIn(
                                      context,
                                      widget.mobileNumber,
                                      otpController.text,
                                      widget.fullName,
                                    );
                              } else {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                        "Please enter a valid 6-digit OTP."),
                                    backgroundColor: Colors.red,
                                  ),
                                );
                              }
                            },
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
