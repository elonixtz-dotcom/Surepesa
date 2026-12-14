import 'package:flutter/material.dart';
import '../core/theme.dart';

/// Calm warm Prism field, used only on focused journeys and completion.
class PrismScene extends StatelessWidget {
  const PrismScene({super.key,required this.stage,required this.child,this.accent=SpColors.teal});
  final int stage;
  final Widget child;
  final Color accent;
  @override
  Widget build(BuildContext context){
    final reduced=MediaQuery.of(context).disableAnimations;
    return Stack(fit:StackFit.expand,children:[
      const ColoredBox(color:SpColors.ground),
      AnimatedContainer(duration:reduced?Duration.zero:const Duration(milliseconds:360),
        decoration:BoxDecoration(gradient:RadialGradient(
          center:stage.isEven?const Alignment(.95,-.85):const Alignment(-.85,.45),
          radius:1.15,colors:[accent.withValues(alpha:.15),SpColors.ground]))),
      child,
    ]);
  }
}

class JourneyStations extends StatelessWidget{
  const JourneyStations({super.key,required this.labels,required this.active});
  final List<String> labels;
  final int active;
  @override
  Widget build(BuildContext context)=>Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
    for(var i=0;i<labels.length;i++)Expanded(child:Column(children:[
      Row(children:[
        Expanded(child:Container(height:1,color:i==0?Colors.transparent:i<=active?SpColors.teal:SpColors.border)),
        Container(width:26,height:26,alignment:Alignment.center,
          decoration:BoxDecoration(shape:BoxShape.circle,color:i<=active?SpColors.teal:Colors.white,
            border:Border.all(color:i<=active?SpColors.teal:SpColors.border)),
          child:i<active?const Icon(Icons.check,size:14,color:Colors.white):
            Text((i+1).toString(),style:TextStyle(fontSize:12,fontWeight:FontWeight.w700,color:i<=active?Colors.white:SpColors.inkMuted))),
        Expanded(child:Container(height:1,color:i==labels.length-1?Colors.transparent:i<active?SpColors.teal:SpColors.border)),
      ]),
      const SizedBox(height:5),
      Text(labels[i],textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:i<=active?SpColors.ink:SpColors.inkMuted,
        fontWeight:i==active?FontWeight.w800:FontWeight.w500)),
    ])),
  ]);
}

/// Brief directional transition; no validation or financial side effects.
class JourneyTransition extends StatelessWidget{
  const JourneyTransition({super.key,required this.child,this.backwards=false});
  final Widget child;
  final bool backwards;
  @override
  Widget build(BuildContext context){
    final reduced=MediaQuery.of(context).disableAnimations;
    return AnimatedSwitcher(duration:reduced?Duration.zero:const Duration(milliseconds:280),
      transitionBuilder:(child,animation)=>FadeTransition(opacity:animation,
        child:SlideTransition(position:Tween<Offset>(begin:Offset(reduced?0:backwards?-.035:.035,0),end:Offset.zero)
          .animate(CurvedAnimation(parent:animation,curve:Curves.easeOutCubic)),child:child)),
      child:child);
  }
}

class CompletionCue extends StatelessWidget{
  const CompletionCue({super.key,required this.success,required this.pending});
  final bool success,pending;
  @override
  Widget build(BuildContext context){
    final reduced=MediaQuery.of(context).disableAnimations;
    final color=success?SpColors.positive:pending?SpColors.warning:SpColors.negative;
    return Semantics(label:success?'Completed':pending?'Pending':'Failed',child:TweenAnimationBuilder<double>(
      tween:Tween(begin:reduced?1:.76,end:1),duration:reduced?Duration.zero:const Duration(milliseconds:420),
      curve:Curves.easeOutCubic,builder:(_,value,child)=>Transform.scale(scale:value,child:child),
      child:Container(width:76,height:76,alignment:Alignment.center,
        decoration:BoxDecoration(shape:BoxShape.circle,color:color.withValues(alpha:.10),border:Border.all(color:color.withValues(alpha:.22))),
        child:Icon(success?Icons.check_circle_rounded:pending?Icons.schedule_rounded:Icons.error_outline_rounded,size:47,color:color))));
  }
}
