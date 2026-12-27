import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;

/// Lightweight, offline-first motion primitives used across POS PRO.
class DarkModeWipe extends StatelessWidget {
  const DarkModeWipe({super.key, required this.animation, required this.child});
  final Animation<double> animation; final Widget child;
  @override Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, child) => ClipPath(
      clipper: _CircleRevealClipper(animation.value),
      child: child,
    ),
  );
}
class _CircleRevealClipper extends CustomClipper<Path> {
  _CircleRevealClipper(this.progress); final double progress;
  @override Path getClip(Size size) {
    final center=Offset(size.width/2,size.height/2);
    final radius=math.sqrt(size.width*size.width+size.height*size.height)*progress;
    return Path()..addOval(Rect.fromCircle(center:center,radius:radius));
  }
  @override bool shouldReclip(_CircleRevealClipper old)=>old.progress!=progress;
}

class NumberOdometer extends StatelessWidget {
  const NumberOdometer({super.key,required this.value,this.style});
  final String value; final TextStyle? style;
  @override Widget build(BuildContext context)=>AnimatedSwitcher(
    duration:const Duration(milliseconds:420),transitionBuilder:(child,animation)=>ClipRect(
      child:SlideTransition(position:Tween<Offset>(begin:const Offset(0,.7),end:Offset.zero).animate(animation),child:FadeTransition(opacity:animation,child:child))),
    child:Text(value,key:ValueKey(value),style:style,maxLines:1,overflow:TextOverflow.ellipsis));
}

class TextDecodeReveal extends StatefulWidget {
  const TextDecodeReveal({super.key,required this.text,this.style});
  final String text; final TextStyle? style;
  @override State<TextDecodeReveal> createState()=>_TextDecodeRevealState();
}
class _TextDecodeRevealState extends State<TextDecodeReveal> {
  bool shown=false;
  @override void initState(){super.initState();WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)setState(()=>shown=true);});}
  @override Widget build(BuildContext context)=>AnimatedOpacity(opacity:shown?1:0,duration:const Duration(milliseconds:500),child:Text(widget.text,style:widget.style));
}

class DragLift extends StatefulWidget {
  const DragLift({super.key,required this.child,this.onDragStart,this.onDragEnd});
  final Widget child; final VoidCallback? onDragStart; final VoidCallback? onDragEnd;
  @override State<DragLift> createState()=>_DragLiftState();
}
class _DragLiftState extends State<DragLift>{
 bool lifted=false;
 @override Widget build(BuildContext context)=>AnimatedScale(scale:lifted?1.035:1,duration:const Duration(milliseconds:140),child:AnimatedContainer(
  duration:const Duration(milliseconds:140),decoration:BoxDecoration(boxShadow:lifted?[BoxShadow(color:Colors.black.withValues(alpha:.16),blurRadius:18,offset:const Offset(0,8))]:[]),
  child:Listener(
    onPointerDown:(_){setState(()=>lifted=true);widget.onDragStart?.call();},
    onPointerUp:(_){setState(()=>lifted=false);widget.onDragEnd?.call();},
    onPointerCancel:(_){setState(()=>lifted=false);widget.onDragEnd?.call();},
    child:widget.child)));
}

class AvatarFanOut extends StatelessWidget {
 const AvatarFanOut({super.key,required this.avatars,this.overlap=10}); final List<Widget> avatars; final double overlap;
 @override Widget build(BuildContext context)=>SizedBox(height:38,width:38+(avatars.length>1?(avatars.length-1)*(38-overlap):0),child:Stack(children:[
  for(var i=0;i<avatars.length;i++)Positioned(left:i*(38-overlap),child:avatars[i])]));
}

class ToastStack extends StatelessWidget {
 const ToastStack({super.key,required this.children}); final List<Widget> children;
 @override Widget build(BuildContext context)=>Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
  for(var i=0;i<children.length;i++)TweenAnimationBuilder<Offset>(tween:Tween(begin:const Offset(0,.16),end:Offset.zero),duration:Duration(milliseconds:220+i*55),curve:Curves.easeOutCubic,builder:(context,offset,child)=>Transform.translate(offset:Offset(0,offset.dy*24),child:child),child:Padding(padding:const EdgeInsets.only(bottom:8),child:children[i]))]);
}

class SwipeActionTile extends StatelessWidget {
 const SwipeActionTile({super.key,required this.child,required this.onDismiss,this.background}); final Widget child; final VoidCallback onDismiss; final Widget? background;
 @override Widget build(BuildContext context)=>Dismissible(key:key??UniqueKey(),direction:DismissDirection.endToStart,onDismissed:(_)=>onDismiss(),background:Align(alignment:Alignment.centerRight,child:background??const Padding(padding:EdgeInsets.all(18),child:Icon(Icons.delete_outline))),child:child);
}

class CheckmarkDraw extends StatelessWidget {
 const CheckmarkDraw({super.key,this.color=Colors.white,this.size=22}); final Color color; final double size;
 @override Widget build(BuildContext context)=>TweenAnimationBuilder<double>(tween:Tween(begin:0,end:1),duration:const Duration(milliseconds:380),builder:(context,value,_)=>CustomPaint(size:Size.square(size),painter:_CheckPainter(value,color)));
}
class _CheckPainter extends CustomPainter {
 _CheckPainter(this.progress,this.color); final double progress; final Color color;
 @override void paint(Canvas canvas,Size size){final p=Paint()..color=color..style=PaintingStyle.stroke..strokeWidth=2.5..strokeCap=StrokeCap.round..strokeJoin=StrokeJoin.round;final path=Path()..moveTo(size.width*.15,size.height*.52)..lineTo(size.width*.42,size.height*.78)..lineTo(size.width*.88,size.height*.2);final metric=path.computeMetrics().first;canvas.drawPath(metric.extractPath(0,metric.length*progress),p);}
 @override bool shouldRepaint(_CheckPainter old)=>old.progress!=progress||old.color!=color;
}

class CarouselDepth extends StatelessWidget {
 const CarouselDepth({super.key,required this.controller,required this.children}); final PageController controller; final List<Widget> children;
 @override Widget build(BuildContext context)=>PageView.builder(controller:controller,itemCount:children.length,itemBuilder:(context,index)=>AnimatedBuilder(animation:controller,child:children[index],builder:(context,child){final page=controller.hasClients?(controller.page??controller.initialPage.toDouble()):controller.initialPage.toDouble();final delta=(page-index).abs().clamp(0.0,1.0).toDouble();return Transform.scale(scale:1-.08*delta,child:Transform.translate(offset:Offset(0,18*delta),child:Opacity(opacity:1-.18*delta,child:child)));}));
}

class DeleteCollapse extends StatelessWidget {
 const DeleteCollapse({super.key,required this.visible,required this.child}); final bool visible; final Widget child;
 @override Widget build(BuildContext context)=>AnimatedSize(duration:const Duration(milliseconds:260),curve:Curves.easeInOut,child:visible?child:const SizedBox(width:0,height:0));
}

class MagneticButton extends StatefulWidget {
 const MagneticButton({super.key,required this.child,required this.onPressed}); final Widget child; final VoidCallback onPressed;
 @override State<MagneticButton> createState()=>_MagneticButtonState();
}
class _MagneticButtonState extends State<MagneticButton>{
 Offset offset=Offset.zero;
 @override Widget build(BuildContext context)=>GestureDetector(onPanUpdate:(d)=>setState(()=>offset=Offset((offset.dx+d.delta.dx).clamp(-5.0,5.0).toDouble(),(offset.dy+d.delta.dy).clamp(-5.0,5.0).toDouble())),onPanEnd:(_)=>setState(()=>offset=Offset.zero),onTap:widget.onPressed,child:AnimatedContainer(duration:const Duration(milliseconds:180),transform:Matrix4.translationValues(offset.dx,offset.dy,0),child:widget.child));
}

class ToggleSquash extends StatelessWidget {
 const ToggleSquash({super.key,required this.value,required this.onChanged}); final bool value; final ValueChanged<bool>? onChanged;
 @override Widget build(BuildContext context)=>AnimatedScale(scale:value?1.06:1,duration:const Duration(milliseconds:140),child:Switch(value:value,onChanged:onChanged));
}

class TabPillGlide extends StatelessWidget {
 const TabPillGlide({super.key,required this.selected,required this.child}); final bool selected; final Widget child;
 @override Widget build(BuildContext context)=>AnimatedContainer(duration:const Duration(milliseconds:240),curve:Curves.easeOutCubic,padding:const EdgeInsets.symmetric(horizontal:14,vertical:9),decoration:BoxDecoration(color:selected?Theme.of(context).colorScheme.primary:Colors.transparent,borderRadius:BorderRadius.circular(24)),child:DefaultTextStyle.merge(style:TextStyle(color:selected?Theme.of(context).colorScheme.onPrimary:Theme.of(context).colorScheme.onSurface),child:child));
}

class HoldToConfirm extends StatefulWidget {
 const HoldToConfirm({super.key,required this.label,required this.onConfirmed,this.holdDuration=const Duration(milliseconds:900)}); final Widget label; final VoidCallback onConfirmed; final Duration holdDuration;
 @override State<HoldToConfirm> createState()=>_HoldToConfirmState();
}
class _HoldToConfirmState extends State<HoldToConfirm> with SingleTickerProviderStateMixin{
 late final AnimationController controller=AnimationController(vsync:this,duration:widget.holdDuration)..addStatusListener((s){if(s==AnimationStatus.completed)widget.onConfirmed();});
 @override void dispose(){controller.dispose();super.dispose();}
 @override Widget build(BuildContext context)=>GestureDetector(onLongPressStart:(_)=>controller.forward(),onLongPressEnd:(_)=>controller.reverse(),child:AnimatedBuilder(animation:controller,builder:(context,_)=>Stack(alignment:Alignment.center,children:[widget.label,Positioned.fill(child:IgnorePointer(child:LinearProgressIndicator(value:controller.value,backgroundColor:Colors.transparent)))])));
}

class ButtonToProgress extends StatelessWidget {
 const ButtonToProgress({super.key,required this.busy,required this.label,required this.onPressed}); final bool busy; final String label; final VoidCallback? onPressed;
 @override Widget build(BuildContext context)=>AnimatedContainer(duration:const Duration(milliseconds:220),width:busy?54.0:double.infinity,child:FilledButton(onPressed:busy?null:onPressed,child:AnimatedSwitcher(duration:const Duration(milliseconds:180),child:busy?const SizedBox(key:ValueKey('busy'),height:18,width:18,child:CircularProgressIndicator(strokeWidth:2)):Text(label,key:const ValueKey('label')))));
}

class SearchExpand extends StatelessWidget {
 const SearchExpand({super.key,required this.expanded,required this.controller,this.onChanged}); final bool expanded; final TextEditingController controller; final ValueChanged<String>? onChanged;
 @override Widget build(BuildContext context)=>AnimatedContainer(duration:const Duration(milliseconds:240),width:expanded?260:48,child:TextField(controller:controller,onChanged:onChanged,decoration:InputDecoration(prefixIcon:const Icon(Icons.search),hintText:expanded?'Search':'',isDense:true)));
}

class SkeletonHandoff extends StatelessWidget {
 const SkeletonHandoff({super.key,required this.loading,required this.content}); final bool loading; final Widget content;
 @override Widget build(BuildContext context)=>AnimatedSwitcher(duration:const Duration(milliseconds:260),child:loading?const _Skeleton(key:ValueKey('skeleton')):KeyedSubtree(key:const ValueKey('content'),child:content));
}
class _Skeleton extends StatelessWidget {
 const _Skeleton({super.key});
 @override Widget build(BuildContext context)=>Column(children:List.generate(3,(_)=>Padding(padding:const EdgeInsets.only(bottom:10),child:Container(height:58,decoration:BoxDecoration(color:Theme.of(context).colorScheme.onSurface.withValues(alpha:.07),borderRadius:BorderRadius.circular(14))))));
}

class OriginAwareMenu extends StatelessWidget {
 const OriginAwareMenu({super.key,required this.child,required this.items,this.onSelected}); final Widget child; final List<PopupMenuEntry<String>> items; final ValueChanged<String>? onSelected;
 @override Widget build(BuildContext context)=>PopupMenuButton<String>(itemBuilder:(_)=>items,onSelected:onSelected,tooltip:'More actions',child:child);
}

class VelocityTiltCard extends StatefulWidget {
 const VelocityTiltCard({super.key,required this.child}); final Widget child;
 @override State<VelocityTiltCard> createState()=>_VelocityTiltCardState();
}
class _VelocityTiltCardState extends State<VelocityTiltCard>{
 double x=0,y=0;
 @override Widget build(BuildContext context)=>LayoutBuilder(builder:(context,constraints)=>Listener(
  onPointerMove:(event)=>setState(() {
    final width=constraints.maxWidth.isFinite&&constraints.maxWidth>0?constraints.maxWidth:1;
    final height=constraints.maxHeight.isFinite&&constraints.maxHeight>0?constraints.maxHeight:1;
    x=((event.localPosition.dx/width)-.5).clamp(-.08,.08).toDouble();
    y=((event.localPosition.dy/height)-.5).clamp(-.08,.08).toDouble();
  }),
  onPointerUp:(_)=>setState(() { x=0; y=0; }),
  onPointerCancel:(_)=>setState(() { x=0; y=0; }),
  child:AnimatedContainer(duration:const Duration(milliseconds:180),transform:Matrix4.identity()..setEntry(3,2,.001)..rotateX(y)..rotateY(x),child:widget.child)));
}

class LiquidHeart extends StatefulWidget {
 const LiquidHeart({super.key,this.initialValue=false,this.onChanged}); final bool initialValue; final ValueChanged<bool>? onChanged;
 @override State<LiquidHeart> createState()=>_LiquidHeartState();
}
class _LiquidHeartState extends State<LiquidHeart> with SingleTickerProviderStateMixin{
 late bool liked=widget.initialValue;
 @override Widget build(BuildContext context)=>IconButton(onPressed:(){setState(()=>liked=!liked);widget.onChanged?.call(liked);},icon:AnimatedScale(scale:liked?1.28:1,duration:const Duration(milliseconds:220),curve:Curves.elasticOut,child:Icon(liked?Icons.favorite:Icons.favorite_border,color:liked?Colors.pink:null)));
}
