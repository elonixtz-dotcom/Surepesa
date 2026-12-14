import 'package:flutter/material.dart';
import '../core/theme.dart';

/// Reuses the previously bundled Merchant/POS brand artwork. The marks identify
/// providers only; they do not imply authorization, acceptance or partnership.
class ProviderMark extends StatelessWidget {
  const ProviderMark(this.provider,{super.key,this.width=54,this.height=36});
  final String provider;
  final double width,height;
  static const _assets={
    'M-Pesa':'mpesa.png','Airtel Money':'airtel.png','Mixx by Yas':'mixx.png',
    'HaloPesa':'halopesa.png','CRDB':'crdb.png',
  };
  @override
  Widget build(BuildContext context){
    final asset=_assets[provider];
    Widget fallback()=>Icon(Icons.account_balance_wallet_outlined,size:22,color:SpColors.ink2);
    return Container(width:width,height:height,padding:const EdgeInsets.all(4),
      decoration:BoxDecoration(color:Colors.white,borderRadius:BorderRadius.circular(9),
        border:Border.all(color:SpColors.line)),
      child:asset==null?fallback():Image.asset('assets/payment-brands/'+asset,
        fit:BoxFit.contain,semanticLabel:provider,errorBuilder:(_,__,___)=>fallback()));
  }
}
